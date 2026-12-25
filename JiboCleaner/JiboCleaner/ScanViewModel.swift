import SwiftUI
import Foundation
import UIKit

// MARK: - 扫描视图模型（全盘 · 前台/后台 · 暂停/继续）

@MainActor
final class ScanViewModel: ObservableObject {
    @Published var scanning = false
    @Published var paused = false
    @Published var progress = ScanProgress()
    @Published var result: ScanResult?
    @Published var errorText: String?
    @Published var lastFreed: Int64 = 0
    @Published var toast: String?
    @Published private(set) var selectedPaths: Set<String> = []
    /// 进度环用的单调百分比（0…0.95），扫描完成时置 1
    @Published private(set) var barFraction: Double = 0
    /// 当前是否持有后台执行权（切到后台后 iOS 给的那段）
    @Published private(set) var hasBackgroundTime = false
    /// 扫描档位（极速 / 全盘）
    @Published var mode: ScanMode = .full
    /// 回收站镜像
    @Published private(set) var trashEntries: [TrashEntry] = []
    @Published private(set) var trashBytes: Int64 = 0
    /// 索引读坏了（不是真的空），UI 要给出重建入口
    @Published private(set) var trashBroken = false
    /// 后台读索引中（回收站页首帧先给壳，不阻塞）
    @Published private(set) var trashLoading = false
    /// 最近一次「移入回收站」的批次，用于撤销
    @Published private(set) var lastBatch: [TrashEntry] = []
    /// 剩余时间文案
    @Published private(set) var etaText: String = ""
    /// 当前展示的是不是缓存结果，以及缓存产生时间
    @Published private(set) var isCached = false
    @Published private(set) var cachedAt: Date?
    /// 导出报告：报告正文 + 文件路径（应用内预览，不依赖系统分享面板）
    @Published var reportText: String?
    @Published var showReport = false
    @Published private(set) var reportPath: String = ""
    /// 清理历史（趋势图）
    @Published private(set) var history: [CleanRecord] = []
    /// 白名单镜像
    @Published private(set) var whitelist: [String] = []
    @Published var showHistory = false
    @Published var showWhitelist = false
    @Published var showEnv = false
    @Published var showTrash = false
    /// 回收站操作进行中（清空/恢复），用来禁用重复点击并显示进度
    @Published private(set) var trashBusy = false
    @Published private(set) var trashProgress: String = ""

    private var task: Task<Void, Never>?
    private var engine: ScanEngine?
    private var backgroundToken: UIBackgroundTaskIdentifier = .invalid
    private var observers: [NSObjectProtocol] = []
    /// 每次扫描递增；旧扫描的回调据此丢弃，避免停止后又被旧结果覆盖
    private var generation = 0
    private var startedAt: Date?

    var selectedCount: Int { selectedPaths.count }
    var selectedSize: Int64 {
        guard let r = result else { return 0 }
        return r.items.filter { selectedPaths.contains($0.path) }.reduce(0) { $0 + $1.size }
    }
    /// 勾选里最需要提醒的一条风险（nil = 全是常规项）
    var selectedRiskNote: String? {
        selectedItems.compactMap { ScanEngine.riskNote($0) }.first
    }
    var selectedRiskCount: Int {
        selectedItems.filter { ScanEngine.riskNote($0) != nil }.count
    }

    /// 删除确认框正文（含风险提示）
    var deleteConfirmMessage: String {
        var body = "将永久删除 \(ByteFmt.string(selectedSize)) 的文件。\n\n系统区、越狱核心、dpkg 数据库一律受保护，不参与删除。"
        if let risk = selectedRiskNote {
            body = "注意：选中的 \(selectedCount) 项里有 \(selectedRiskCount) 项可能影响使用：\n\(risk)\n\n" + body
        }
        return body
    }

    var selectedItems: [ScanItem] {
        guard let r = result else { return [] }
        return r.items.filter { selectedPaths.contains($0.path) }
    }

    init() {
        TrashStore.shared.purgeOld(days: 7)
        history = CleanHistory.shared.records
        whitelist = WhitelistStore.shared.paths
        trashEntries = TrashStore.shared.entries
        trashBytes = TrashStore.shared.totalBytes
        // 24 小时内的上次结果直接展示，省掉一次全盘等待
        if let cached = ScanCache.load() , !cached.items.isEmpty {
            result = cached
            isCached = true
            cachedAt = ScanCache.cachedDate()
        }
    }

    // MARK: 生命周期绑定
    func bindLifecycle() {
        guard observers.isEmpty else { return }
        let c = NotificationCenter.default
        observers.append(
            c.addObserver(forName: .jiboTrashUpdated, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshTrash() }
            }
        )
        observers.append(
            c.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handleForeground() }
            }
        )
        observers.append(
            c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handleBackground() }
            }
        )
    }

    private func handleBackground() {
        guard scanning, let engine else { return }
        requestBackgroundTime(engine: engine)
        progress.phase = "后台扫描中"
    }

    private func handleForeground() {
        endBackgroundTime()
        guard scanning, let engine else { return }
        if engine.isCancelledNow { return }
        engine.resume()
        paused = false
        progress.isPaused = false
    }

    /// 申请后台执行时间：让扫描在 App 被切走后仍能跑完这段时间。
    private func requestBackgroundTime(engine: ScanEngine) {
        guard backgroundToken == .invalid else { return }
        hasBackgroundTime = true
        backgroundToken = UIApplication.shared.beginBackgroundTask(withName: "JiboCleanerScan") { [weak self] in
            Task { @MainActor in
                engine.pause()
                self?.paused = true
                self?.progress.isPaused = true
                self?.progress.phase = "已暂停（回到前台继续）"
                self?.hasBackgroundTime = false
                self?.endBackgroundTime()
            }
        }
    }

    /// 下一次扫描强制忽略增量缓存
    private var forceFullOnce = false

    private func endBackgroundTime() {
        guard backgroundToken != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundToken)
        backgroundToken = .invalid
        hasBackgroundTime = false
    }

    // MARK: 扫描控制
    func scan() {
        scan(mode: mode)
    }

    func scan(mode selected: ScanMode) {
        guard !scanning else { return }
        generation += 1
        let gen = generation
        scanning = true
        paused = false
        errorText = nil
        result = nil
        selectedPaths = []
        progress = ScanProgress()
        barFraction = 0

        mode = selected
        isCached = false
        startedAt = Date()
        etaText = ""
        lastBatch = []
        let skip = (forceFullOnce || !selected.config.useIncremental) ? [:] : CleanRootCache.load()
        forceFullOnce = false
        let engine = ScanEngine(config: selected.config, skipRoots: skip)
        self.engine = engine

        task = Task.detached(priority: .userInitiated) { [weak self] in
            let r = engine.run { p in
                Task { @MainActor [weak self] in
                    guard let self, self.scanning, self.generation == gen else { return }
                    self.progress = p
                    self.updateETA(p)
                    // 单调不回退，避免队列增长时进度条来回跳
                    let target = min(0.97, p.fraction)
                    if target > self.barFraction { self.barFraction = target }
                }
            }
            let wasCancelled = engine.isCancelledNow
            let wasPaused = engine.isPausedNow
            await MainActor.run { [weak self] in
                guard let self, self.generation == gen else { return }
                var out = r
                out.complete = !wasCancelled && !wasPaused
                out.modeTitle = selected.title
                out.elapsed = Date().timeIntervalSince(self.startedAt ?? Date())
                self.refreshTrash()
                self.result = out
                self.isCached = false
                self.cachedAt = out.items.isEmpty ? nil : Date()
                if !out.items.isEmpty { ScanCache.save(out) }
                if !wasCancelled, let roots = engine.makeCleanRoots() {
                    CleanRootCache.save(roots)
                }
                self.scanning = false
                self.paused = false
                self.engine = nil
                self.task = nil
                self.endBackgroundTime()
                self.barFraction = 1
                if wasCancelled {
                    self.toast = "扫描已停止，结果不完整"
                } else if wasPaused {
                    self.toast = "扫描已暂停，继续可接着扫"
                } else {
                    self.toast = "扫描完成 · \(out.items.count) 项"
                }
                self.selectDefaults()
            }
        }
    }

    /// 停止：只让引擎尽快收尾，已扫到的结果照常落地（complete=false → 界面标「结果不完整」）。
    /// 不要在这里 ++generation，否则 run() 的收尾回调被丢弃，停下来等于白扫。
    func cancel() {
        guard scanning else { return }
        engine?.cancel()
        endBackgroundTime()
        paused = false
        progress.isPaused = false
        progress.phase = "正在停止"
    }

    /// 忽略增量缓存，整盘硬扫一遍（长按扫描按钮触发）
    func startFullRescan() {
        forceFullOnce = true
        scan(mode: .full)
    }

    /// 重扫：旧扫描直接作废，不落结果
    /// 回到首页：清掉本次结果与勾选，保留回收站
    func reset() {
        if scanning {
            generation += 1
            engine?.cancel()
            endBackgroundTime()
            task?.cancel()
            task = nil
            engine = nil
        }
        scanning = false
        paused = false
        result = nil
        selectedPaths = []
        lastBatch = []
        progress = ScanProgress()
        barFraction = 0
        etaText = ""
        errorText = nil
        isCached = false
        cachedAt = nil
        ScanCache.clear()
    }

    func rescan() {
        if scanning {
            generation += 1
            engine?.cancel()
            endBackgroundTime()
            task?.cancel()
            task = nil
            engine = nil
            scanning = false
            paused = false
        }
        scan()
    }

    func pause() {
        guard scanning, let engine else { return }
        engine.pause()
        paused = true
        progress.isPaused = true
        progress.phase = "已暂停"
    }

    func resume() {
        guard scanning, let engine else { return }
        engine.resume()
        paused = false
        progress.isPaused = false
        progress.phase = "全盘扫描"
    }

    func togglePause() {
        if paused { resume() } else { pause() }
    }

    // MARK: 勾选
    func selectDefaults() {
        guard let r = result else { return }
        selectedPaths = Set(
            r.items
                // 0 字节的空文件勾了也腾不出空间，只会让「已选 N 项 · 0 B」看起来像 bug
                .filter { $0.kind.defaultSelected && $0.size > 0 && ScanEngine.isDeletable($0) }
                .map { $0.path }
        )
    }

    func isSelected(_ item: ScanItem) -> Bool { selectedPaths.contains(item.path) }

    func toggle(_ item: ScanItem) {
        guard ScanEngine.isDeletable(item) else {
            toast = "该路径受保护，不进清理列表"
            clearToastLater()
            return
        }
        if selectedPaths.contains(item.path) {
            selectedPaths.remove(item.path)
        } else {
            selectedPaths.insert(item.path)
        }
    }

    func kindFullySelected(_ kind: ItemKind) -> Bool {
        guard let r = result else { return false }
        let items = r.items(for: kind).filter { ScanEngine.isDeletable($0) }
        guard !items.isEmpty else { return false }
        return items.allSatisfy { selectedPaths.contains($0.path) }
    }

    /// 一次性勾选/取消某组条目（App 分组视图用）
    func toggleAll(_ items: [ScanItem]) {
        guard !items.isEmpty else { return }
        let paths = items.map { $0.path }
        let allOn = paths.allSatisfy { selectedPaths.contains($0) }
        if allOn {
            for p in paths { selectedPaths.remove(p) }
        } else {
            for p in paths { selectedPaths.insert(p) }
        }
    }

    func toggleKind(_ kind: ItemKind) {
        guard let r = result else { return }
        let items = r.items(for: kind)
        if kindFullySelected(kind) {
            items.forEach { selectedPaths.remove($0.path) }
        } else {
            items.filter { ScanEngine.isDeletable($0) }.forEach { selectedPaths.insert($0.path) }
        }
    }

    func select(_ items: [ScanItem]) {
        items.filter { ScanEngine.isDeletable($0) }.forEach { selectedPaths.insert($0.path) }
    }

    func deselect(_ items: [ScanItem]) { items.forEach { selectedPaths.remove($0.path) } }

    // MARK: 删除
    private func updateETA(_ p: ScanProgress) {
        guard let t0 = startedAt, p.fraction > 0.03, p.fraction < 0.995 else {
            etaText = ""
            return
        }
        let elapsed = Date().timeIntervalSince(t0)
        let remain = elapsed * (1 - p.fraction) / p.fraction
        guard remain.isFinite, remain > 3 else {
            etaText = ""
            return
        }
        etaText = remain < 60
            ? "约剩 \(Int(remain.rounded())) 秒"
            : "约剩 \(Int((remain / 60).rounded())) 分钟"
    }

    /// deep=false 只同步内存索引（不碰磁盘），打开回收站/列表刷新都走这个，避免条目多时卡住
    func refreshTrash(deep: Bool = false) {
        // 主线程不再读盘：reload 只在后台做，这里只取内存镜像
        trashEntries = TrashStore.shared.entries
        trashBytes = TrashStore.shared.totalBytes
        trashBroken = TrashStore.shared.indexState == .broken
    }

    /// 索引坏了：从回收站目录重建条目
    func rebuildTrashIndex() {
        guard !trashBusy else { return }
        trashBusy = true
        trashProgress = "正在重建索引"
        DispatchQueue.global(qos: .userInitiated).async {
            let n = TrashStore.shared.rebuildFromDisk()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshTrash()
                self.trashBusy = false
                self.trashProgress = ""
                self.toast = n > 0 ? "已从目录重建 \(n) 条记录" : "回收站目录里没有可恢复的文件"
            }
        }
    }

    /// 回收站页进入时调用：先出界面，索引在后台读
    func loadTrashAsync() {
        guard !trashBusy else { return }
        trashLoading = true
        TrashStore.shared.reloadAsync { [weak self] list, bytes, state in
            guard let self else { return }
            self.trashEntries = list
            self.trashBytes = bytes
            self.trashBroken = (state == .broken)
            self.trashLoading = false
        }
    }

    func openTrash() {
        showTrash = true
        loadTrashAsync()
    }

    func undoLastDelete() {
        guard !lastBatch.isEmpty, !trashBusy else { return }
        let batch = lastBatch
        trashBusy = true
        trashProgress = "正在撤销 0/\(batch.count)"
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = 0
            var failMsg = ""
            for (i, e) in batch.enumerated() {
                let r = TrashStore.shared.restoreDetailed(e)
                if r.ok { ok += 1 } else if failMsg.isEmpty { failMsg = r.message }
                Task { @MainActor in self.trashProgress = "正在撤销 \(i + 1)/\(batch.count)" }
            }
            Task { @MainActor in
                self.trashBusy = false
                self.trashProgress = ""
                self.lastBatch = []
                self.refreshTrash()
                ScanCache.clear()
                self.isCached = false
                if ok == batch.count {
                    self.toast = "已恢复 \(ok) 项，重扫一次即可重新看到"
                } else {
                    self.toast = "恢复 \(ok)/\(batch.count) 项，其余失败：\(failMsg)"
                }
                self.clearToastLater(6)
            }
        }
    }

    /// 单项彻底删除（恢复不了时的出口）
    func deleteTrashEntry(_ entry: TrashEntry) {
        guard !trashBusy else { return }
        trashBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var msg = ""
            if FileManager.default.fileExists(atPath: entry.trashed) {
                do { try FileManager.default.removeItem(atPath: entry.trashed) }
                catch { msg = TrashStore.reason(error) }
            }
            Task { @MainActor in
                self.trashBusy = false
                if msg.isEmpty {
                    TrashStore.shared.dropEntry(entry)
                    self.toast = "已彻底删除 \(entry.label.isEmpty ? String(entry.name.prefix(8)) : entry.label)"
                } else {
                    self.toast = "删除失败：\(msg)"
                }
                self.refreshTrash()
                self.clearToastLater(6)
            }
        }
    }

    /// 导出可读报告到 Documents，返回文件路径用于分享
    @discardableResult
    func exportReport() -> URL? {
        guard let r = result else { return nil }
        var lines: [String] = []
        lines.append("清道夫 扫描报告")
        lines.append("生成时间：\(Self.fmt.string(from: Date()))")
        if isCached, let d = cachedAt {
            lines.append("结果来源：缓存（\(Self.fmt.string(from: d))）")
        }
        lines.append("档位：\(r.modeTitle.isEmpty ? "未知" : r.modeTitle)")
        lines.append("耗时：\(Int(r.elapsed.rounded())) 秒 · 遍历 \(r.dirs) 个目录")
        lines.append("完整：\(r.complete ? "是" : "否（被中断）")")
        lines.append("合计：\(ByteFmt.string(r.totalSize)) · \(r.items.count) 项")
        lines.append("")

        for k in ItemKind.allCases {
            let list = r.items(for: k)
            guard !list.isEmpty else { continue }
            lines.append("== \(k.rawValue) · \(list.count) 项 · \(ByteFmt.string(r.size(for: k))) ==")
            for it in list.prefix(500) {
                lines.append("  \(ByteFmt.string(it.size))\t\(it.path)")
            }
            if list.count > 500 { lines.append("  … 另有 \(list.count - 500) 项未列出") }
            lines.append("")
        }

        if !r.groups.isEmpty {
            lines.append("== 同包多版本 ==")
            for g in r.groups {
                lines.append("  \(g.title) · \(g.items.count) 个版本 · \(ByteFmt.string(g.totalSize))")
                for it in g.items {
                    lines.append("    [\(it.versionString.isEmpty ? "?" : it.versionString)] \(it.path)")
                }
            }
        }

        let text = lines.joined(separator: "\n")
        let name = "JiboCleaner-report-\(Int(Date().timeIntervalSince1970)).txt"
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard let dir = dir else { return nil }
        let url = dir.appendingPathComponent(name)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            toast = "导出失败：\(error.localizedDescription)"
            clearToastLater()
            return nil
        }
        reportText = text
        reportPath = url.path
        showReport = true
        return url
    }

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    func emptyTrash() {
        guard !trashBusy, !trashEntries.isEmpty else { return }
        trashBusy = true
        trashProgress = "正在清空 0/\(trashEntries.count)"
        DispatchQueue.global(qos: .userInitiated).async {
            let res = TrashStore.shared.emptyDetailed { done, total in
                Task { @MainActor in self.trashProgress = "正在清空 \(done)/\(total)" }
            }
            Task { @MainActor in
                self.trashBusy = false
                self.trashProgress = ""
                self.lastBatch = []
                self.refreshTrash()
                if res.failed.isEmpty {
                    self.toast = "已清空 \(res.ok) 项 · 释放 \(ByteFmt.string(res.freed))"
                } else {
                    let why = res.failed.first.map { "\($0.0)：\($0.1)" } ?? ""
                    self.toast = "清空 \(res.ok) 项，\(res.failed.count) 项失败 — \(why)"
                }
                self.clearToastLater(6)
            }
        }
    }

    func restore(_ entry: TrashEntry) {
        guard !trashBusy else { return }
        trashBusy = true
        trashProgress = "正在恢复 \(entry.name.prefix(8))…"
        DispatchQueue.global(qos: .userInitiated).async {
            let r = TrashStore.shared.restoreDetailed(entry)
            Task { @MainActor in
                self.trashBusy = false
                self.trashProgress = ""
                if r.ok { ScanCache.clear() }
                self.refreshTrash()
                self.toast = r.message
                self.clearToastLater(r.ok ? 3 : 8)
            }
        }
    }

    func restoreAll() {
        guard !trashBusy, !trashEntries.isEmpty else { return }
        let total = trashEntries.count
        trashBusy = true
        trashProgress = "正在恢复 0/\(total)"
        DispatchQueue.global(qos: .userInitiated).async {
            let res = TrashStore.shared.restoreAllDetailed { done, all in
                Task { @MainActor in self.trashProgress = "正在恢复 \(done)/\(all)" }
            }
            Task { @MainActor in
                self.trashBusy = false
                self.trashProgress = ""
                self.lastBatch = []
                self.refreshTrash()
                if res.ok > 0 {
                    ScanCache.clear()
                    self.isCached = false
                }
                if res.failed.isEmpty {
                    self.toast = "已全部恢复 \(res.ok) 项"
                } else {
                    let why = res.failed.first.map { "\($0.0.prefix(8))：\($0.1)" } ?? ""
                    self.toast = "恢复 \(res.ok)/\(total) 项，\(res.failed.count) 项失败 — \(why)"
                }
                self.clearToastLater(res.failed.isEmpty ? 4 : 8)
            }
        }
    }

    func dropTrashEntry(_ entry: TrashEntry) {
        TrashStore.shared.dropEntry(entry)
        refreshTrash()
        toast = "已移除记录"
        clearToastLater()
    }

    func deleteSelected() {
        let victims = selectedItems.filter { ScanEngine.isDeletable($0) }
        guard !victims.isEmpty else {
            toast = "没有可删除的项目"
            clearToastLater()
            return
        }
        // 删除前再过滤一遍受保护项，然后整体移入回收站（同卷 move，秒级完成，可撤销）
        let safe = victims.filter { ScanEngine.isDeletable($0) }
        let res = TrashStore.shared.move(safe)
        let freed = res.bytes
        let failed = res.failed
        lastBatch = res.moved
        refreshTrash()

        if !res.moved.isEmpty { CleanHistory.shared.add(items: safe, bytes: freed); history = CleanHistory.shared.records }
        lastFreed = freed
        toast = failed.isEmpty
            ? "已移入回收站 \(res.moved.count) 项 · \(ByteFmt.string(freed))，可撤销"
            : "已移入 \(res.moved.count) 项，\(failed.count) 项失败"
        clearToastLater()

        if let r = result {
            let gone = Set(res.moved.map { $0.original })
            let still = r.items.filter { !gone.contains($0.path) }
            var nr = ScanResult()
            nr.items = still
            nr.byKind = Dictionary(grouping: still, by: { $0.kind })
            nr.totalSize = still.reduce(0) { $0 + $1.size }
            nr.complete = r.complete
            nr.groups = r.groups.compactMap { g in
                let remain = g.items.filter { !gone.contains($0.path) }
                guard remain.count > 1 else { return nil }
                var ng = g
                ng.items = remain
                return ng
            }
            result = nr
            if nr.items.isEmpty { ScanCache.clear() } else { ScanCache.save(nr) }
        }
        selectedPaths = []
    }

    func reveal(_ item: ScanItem) {
        UIPasteboard.general.string = item.path
        toast = "路径已复制"
        clearToastLater()
    }

    // MARK: 清理历史 / 白名单 / 环境
    func reloadHistory() { CleanHistory.shared.reload(); history = CleanHistory.shared.records }

    var weekFreed: Int64 { history.filter { $0.date >= Date().addingTimeInterval(-7 * 86400) }.reduce(0) { $0 + $1.bytes } }
    var allFreed: Int64 { history.reduce(0) { $0 + $1.bytes } }
    var lastSeven: [(Date, Int64)] { CleanHistory.shared.lastSevenDays() }

    func reloadWhitelist() { WhitelistStore.shared.reload(); whitelist = WhitelistStore.shared.paths }

    func addWhitelist(_ path: String) {
        let k = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard k.hasPrefix("/") else { toast = "请填以 / 开头的绝对路径"; clearToastLater(); return }
        WhitelistStore.shared.add(k)
        reloadWhitelist()
        toast = "已加入保护：\(k)"
        clearToastLater()
    }

    func removeWhitelist(_ path: String) {
        WhitelistStore.shared.remove(path)
        reloadWhitelist()
        toast = "已移出白名单"
        clearToastLater()
    }

    /// 从扫描结果里一键把某个目录加入白名单（方便误报时保护）
    func protect(_ path: String) {
        WhitelistStore.shared.add(path)
        reloadWhitelist()
        if let r = result {
            let still = r.items.filter { !WhitelistStore.shared.contains($0.path) }
            var nr = ScanResult()
            nr.items = still
            nr.byKind = Dictionary(grouping: still, by: { $0.kind })
            nr.totalSize = still.reduce(0) { $0 + $1.size }
            nr.complete = r.complete
            nr.modeTitle = r.modeTitle
            nr.elapsed = r.elapsed
            nr.dirs = r.dirs
            nr.tweakDirs = r.tweakDirs
            nr.groups = r.groups.compactMap { g in
                let remain = g.items.filter { !WhitelistStore.shared.contains($0.path) }
                guard remain.count > 1 else { return nil }
                var ng = g; ng.items = remain; return ng
            }
            result = nr
        }
        toast = "已保护该路径，并从结果中移除"
        clearToastLater()
    }

    func clearToastLater(_ seconds: Double = 3) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if toast != nil { toast = nil }
        }
    }
}
