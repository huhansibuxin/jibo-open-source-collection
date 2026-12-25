import SwiftUI
import UIKit

// MARK: - 主题（深空青绿）
enum Theme {
    static let bg      = Color(red: 0.016, green: 0.043, blue: 0.078)
    static let bgTop   = Color(red: 0.031, green: 0.098, blue: 0.129)
    static let card    = Color(red: 0.055, green: 0.102, blue: 0.157)
    static let cardUp  = Color(red: 0.086, green: 0.149, blue: 0.216)
    static let line    = Color.white.opacity(0.07)
    static let accent  = Color(red: 0.122, green: 0.741, blue: 0.651)
    static let accent2 = Color(red: 0.220, green: 0.741, blue: 0.973)
    static let sub     = Color.white.opacity(0.55)
    static let danger  = Color(red: 0.937, green: 0.325, blue: 0.314)
    static let gold    = Color(red: 1.0, green: 0.816, blue: 0.400)
    static let track   = Color.white.opacity(0.08)

    static var ringGradient: AngularGradient {
        AngularGradient(colors: [accent, accent2, accent],
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(270))
    }
    static var textGradient: LinearGradient {
        LinearGradient(colors: [accent, accent2], startPoint: .leading, endPoint: .trailing)
    }
    static var hGradient: LinearGradient {
        LinearGradient(colors: [accent, accent2], startPoint: .leading, endPoint: .trailing)
    }
    static var background: LinearGradient {
        LinearGradient(colors: [bgTop, bg], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - 主视图
struct ContentView: View {
    @StateObject private var vm = ScanViewModel()
    @State private var showDeleteConfirm = false
    @State private var goKind: ItemKind?
    @State private var goGroup: ItemGroup?
    @State private var kindActive = false
    @State private var groupActive = false
    @State private var showWhatsNew = false
    /// 结果页视图：0 = 按类型，1 = 按 App
    @State private var groupMode = 0
    @State private var bucketShown: AppBucket?
    /// 回收站改为推入式导航：弹窗机制在这台机器上不可靠，点了没反应
    @State private var trashActive = false
    @State private var whatsNew: [ReleaseNote] = []

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()

                Group {
                    if vm.scanning {
                        scanningView
                    } else if vm.result == nil {
                        idleView
                    } else {
                        resultView
                    }
                }

                hiddenLinks
            }
            .navigationBarTitle("清道夫", displayMode: .inline)
            .navigationBarItems(leading: homeButton, trailing: trailingButton)
        }
        .navigationViewStyle(.stack)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .onAppear {
            vm.bindLifecycle()
            vm.loadTrashAsync()
            let pending = Changelog.pending()
            if !pending.isEmpty {
                whatsNew = pending
                showWhatsNew = true
            }
        }
        // 同一视图只能可靠挂一个 sheet：多个 .sheet 会互相覆盖，
        // 表现为「点了没反应」。统一走单一路由。
        .sheet(isPresented: sheetRoute) {
            Group {
                if vm.showHistory {
                    HistoryView(vm: vm)
                } else if vm.showWhitelist {
                    WhitelistView(vm: vm)
                } else if vm.showEnv {
                    EnvView()
                } else if let b = bucketShown {
                    AppBucketView(bucket: b, vm: vm)
                } else if showWhatsNew {
                    WhatsNewView(notes: whatsNew) { showWhatsNew = false }
                } else {
                    EmptyView()
                }
            }
        }
        .alert("确认删除", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除 \(vm.selectedCount) 项", role: .destructive) { vm.deleteSelected() }
        } message: {
            Text(vm.deleteConfirmMessage)
        }
    }

    /// 所有弹窗共用这一个开关，避免多 sheet 互相覆盖导致「点了没反应」
    private var sheetRoute: Binding<Bool> {
        Binding(
            get: {
                vm.showHistory || vm.showWhitelist || vm.showEnv
                    || bucketShown != nil || showWhatsNew
            },
            set: { open in
                guard !open else { return }
                vm.showHistory = false
                vm.showWhitelist = false
                vm.showEnv = false
                bucketShown = nil
                showWhatsNew = false
            }
        )
    }

    // MARK: 导航
    private var hiddenLinks: some View {
        Group {
            NavigationLink(isActive: $kindActive) {
                if let k = goKind {
                    ItemListView(kind: k, vm: vm)
                }
            } label: { EmptyView() }
            .hidden()

            NavigationLink(isActive: $groupActive) {
                if let g = goGroup {
                    GroupView(group: g, vm: vm)
                }
            } label: { EmptyView() }
            .hidden()

            NavigationLink(isActive: $trashActive) {
                TrashView(vm: vm)
            } label: { EmptyView() }
            .hidden()
        }
    }

    private func miniEntry(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.accent)
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.card)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.line, lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
    }

    private func openKind(_ k: ItemKind) { goKind = k; kindActive = true }
    private func openGroup(_ g: ItemGroup) { goGroup = g; groupActive = true }

    /// 结果页专用：清掉结果回到首页，否则扫完之后就再也回不到首页了
    @ViewBuilder
    private var homeButton: some View {
        if vm.result != nil && !vm.scanning {
            Button { vm.reset() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "house.fill")
                        .font(.system(size: 13))
                    Text("首页")
                        .font(.system(size: 13))
                }
                .foregroundStyle(Theme.accent)
            }
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private var trailingButton: some View {
        if vm.result != nil && !vm.scanning {
            Button { vm.rescan() } label: {
                Image(systemName: "arrow.clockwise")
                    .foregroundStyle(Theme.accent)
            }
        } else {
            EmptyView()
        }
    }

    // MARK: 空闲态
    private var idleView: some View {
        // 首页内容比一屏高：交给 ScrollView，避免底部的猫被挤出屏幕
        GeometryReader { geo in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    ZStack {
                        Circle()
                            .fill(Theme.accent.opacity(0.12))
                            .frame(width: 118, height: 118)
                        Circle()
                            .stroke(Theme.accent.opacity(0.35), lineWidth: 1)
                            .frame(width: 118, height: 118)
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 48, weight: .thin))
                            .foregroundStyle(Theme.textGradient)
                    }
                    .padding(.top, 14)

                    VStack(spacing: 8) {
                        Text("全盘扫一遍")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                        Text("ipa、deb、孤儿容器、残留插件、App 卸载残留、\n相似图片、dpkg 缓存、缓存日志、重复文件。")
                            .font(.subheadline)
                            .foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }

                    HStack(spacing: 8) {
                        chip("全盘权限", "lock.open.fill")
                        chip("可暂停续扫", "pause.circle.fill")
                        chip("多版本识别", "square.stack.3d.up.fill")
                    }

                    modePicker

                    Button { vm.scan(mode: vm.mode) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 15, weight: .semibold))
                            Text("开始扫描")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .foregroundStyle(Color(red: 0.01, green: 0.06, blue: 0.08))
                        .frame(maxWidth: 260)
                        .padding(.vertical, 15)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Theme.hGradient)
                        )
                    }
                    .padding(.top, 2)
                    .contextMenu {
                        Button { vm.startFullRescan() } label: {
                            Label("忽略缓存，完整重扫", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                        GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        miniEntry("清理历史", "chart.bar.xaxis") { vm.reloadHistory(); vm.showHistory = true }
                        miniEntry("保护名单", "shield.lefthalf.filled") { vm.reloadWhitelist(); vm.showWhitelist = true }
                        miniEntry("运行环境", "cpu") { vm.showEnv = true }
                        miniEntry("更新内容", "sparkles") {
                            whatsNew = Changelog.pending().isEmpty ? Array(Changelog.all.prefix(1)) : Changelog.pending()
                            showWhatsNew = true
                        }
                    }
                    .padding(.horizontal, 8)

                    if vm.allFreed > 0 {
                        Text("累计已释放 \(ByteFmt.string(vm.allFreed)) · 本周 \(ByteFmt.string(vm.weekFreed))")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub)
                    }

                    if let err = vm.errorText {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(Theme.danger)
                            .padding(.horizontal)
                    }

                    if !vm.trashEntries.isEmpty {
                        Button { trashActive = true } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "trash.slash")
                                    .font(.system(size: 11))
                                Text("回收站 \(vm.trashEntries.count) 项 · \(ByteFmt.string(vm.trashBytes))")
                                    .font(.system(size: 11))
                            }
                            .foregroundStyle(Theme.sub)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Theme.card))
                            .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }

                    // 底部吉祥物：放在内容流里，不再被挤出屏幕
                    MascotStage()
                        .frame(height: 96)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                .frame(minHeight: geo.size.height, alignment: .center)
            }
        }
    }

    /// 极速 / 全盘 切换
    private var modePicker: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(ScanMode.allCases) { m in
                    Button { vm.mode = m } label: {
                        Text(m.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(vm.mode == m ? Color(red: 0.01, green: 0.06, blue: 0.08) : Theme.sub)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(vm.mode == m ? AnyShapeStyle(Theme.hGradient) : AnyShapeStyle(Color.clear))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Theme.line, lineWidth: 1))

            Text(vm.mode.hint)
                .font(.system(size: 10))
                .foregroundStyle(Theme.sub.opacity(0.85))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: 300)
    }

    private func chip(_ text: String, _ icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text).font(.system(size: 11))
        }
        .foregroundStyle(Theme.sub)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Theme.card))
        .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
    }

    // MARK: 扫描中 / 暂停中
    private var scanningView: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 8)

            ZStack {
                Circle()
                    .stroke(Theme.track, lineWidth: 14)
                Circle()
                    .trim(from: 0, to: max(0.006, vm.barFraction))
                    .stroke(Theme.ringGradient,
                            style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.35), value: vm.barFraction)
                Circle()
                    .fill(Theme.card.opacity(0.55))
                    .padding(20)
                CleanParticles(diameter: 216, active: !vm.paused)

                VStack(spacing: 4) {
                    Text("\(Int((vm.barFraction * 100).rounded()))%")
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textGradient)
                    Text("已遍历 \(vm.progress.visitedDirs) 目录")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                    if vm.paused {
                        Text("已暂停")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.gold)
                            .padding(.top, 2)
                    }
                }
            }
            .frame(width: 216, height: 216)
            .overlay(RingMascot(fraction: vm.barFraction,
                                paused: vm.paused,
                                diameter: 216))
            .padding(.vertical, 12)

            VStack(spacing: 8) {
                Text(vm.progress.phase)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text("已发现 \(vm.progress.scanned) 项 · \(ByteFmt.string(vm.progress.foundBytes))")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.accent)
                HStack(spacing: 10) {
                    Text("待扫 \(vm.progress.queued) 目录")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                    if !vm.etaText.isEmpty {
                        Text(vm.etaText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.accent2)
                    }
                }
                Text(vm.progress.currentPath)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.sub.opacity(0.8))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }

            livePills

            if vm.hasBackgroundTime {
                Text("后台执行权已持有：离开 App 仍会继续，系统收权时自动暂停")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.gold)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
            }

            Spacer(minLength: 6)

            HStack(spacing: 12) {
                Button { vm.togglePause() } label: {
                    Text(vm.paused ? "继续" : "暂停")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Theme.accent.opacity(0.55), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                Button { vm.cancel() } label: {
                    Text("停止")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.danger.opacity(0.85))
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
    }

    private var topKinds: [ItemKind] {
        vm.progress.counts.sorted { $0.value > $1.value }.prefix(4).map { $0.key }
    }

    @ViewBuilder
    private var livePills: some View {
        if !topKinds.isEmpty {
            HStack(spacing: 7) {
                ForEach(topKinds, id: \.self) { k in
                    HStack(spacing: 4) {
                        Text(k.shortName)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.sub)
                        Text("\(vm.progress.counts[k] ?? 0)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color(hex: k.tint))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.card))
                    .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                }
            }
        }
    }

    // MARK: 结果
    private var resultView: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let r = vm.result, !r.complete {
                    incompleteBanner
                }
                if vm.isCached {
                    cachedBanner
                }
                if !vm.lastBatch.isEmpty {
                    undoBar
                }
                summaryCard
                groupSwitch
                if groupMode == 0 {
                    kindSection
                } else {
                    appSection
                }
                if let gs = vm.result?.groups, !gs.isEmpty {
                    versionSection(groups: gs)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .sheet(isPresented: $vm.showReport) {
            ReportView(text: vm.reportText ?? "", path: vm.reportPath)
        }
        .overlay(alignment: .top) {
            if let t = vm.toast {
                Text(t)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(red: 0.01, green: 0.06, blue: 0.08))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Theme.accent))
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func metaLine(_ r: ScanResult) -> String {
        let secs = Int(r.elapsed.rounded())
        let time = secs < 60 ? "\(secs) 秒" : "\(secs / 60) 分 \(secs % 60) 秒"
        var line = "\(r.modeTitle)扫描 · \(time) · 遍历 \(r.dirs) 个目录"
        if r.skippedDirs > 0 { line += " · 跳过 \(r.skippedDirs) 个未变目录" }
        if r.lockedCount > 0 { line += " · 微信锁定 \(r.lockedCount) 项" }
        let residue = r.items(for: .zombie).count + r.items(for: .pluginResidue).count
        if r.tweakDirs > 0 {
            line += " · 插件目录 \(r.tweakDirs) 处，残留 \(residue) 项"
        } else {
            line += " · 未找到插件注入目录"
        }
        return line
    }

    private var undoBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("已移入回收站 \(vm.lastBatch.count) 项")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Text("撤销可以放回原位，清空才真正释放空间")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.sub)
            }
            Spacer()
            Button("撤销") { vm.undoLastDelete() }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent2)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent.opacity(0.25), lineWidth: 1))
    }

    private var cachedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 14))
                .foregroundStyle(Theme.accent2)
            VStack(alignment: .leading, spacing: 2) {
                Text("显示上次的扫描结果")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Text(cachedLine)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.sub)
            }
            Spacer()
            Button("重扫") { vm.rescan() }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private var cachedLine: String {
        guard let d = vm.cachedAt else { return "24 小时内的结果，未重新扫描" }
        let f = DateFormatter()
        f.dateFormat = "M月d日 HH:mm"
        return "\(f.string(from: d)) 的结果，24 小时内有效"
    }

    private var incompleteBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(Theme.gold)
            VStack(alignment: .leading, spacing: 3) {
                Text("本次结果不完整")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("扫描被停止或后台超时中断，部分目录没走完。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
            }
            Spacer()
            Button("重扫") { vm.rescan() }
                .font(.system(size: 12))
                .foregroundStyle(Theme.accent)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    // MARK: 概览卡
    private var summaryCard: some View {
        VStack(spacing: 8) {
            Text(ByteFmt.string(vm.result?.totalSize ?? 0))
                .font(.system(size: 42, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textGradient)
            Text("可清理 \(vm.result?.items.count ?? 0) 项")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)

            if let r = vm.result, !r.modeTitle.isEmpty {
                Text(metaLine(r))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.sub.opacity(0.75))
            }

            if vm.selectedCount > 0 {
                VStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.track)
                            Capsule()
                                .fill(Theme.hGradient)
                                .frame(width: max(4, geo.size.width * selectedRatio))
                        }
                    }
                    .frame(height: 6)
                    .padding(.horizontal, 22)

                    Text("已选 \(vm.selectedCount) 项 · \(ByteFmt.string(vm.selectedSize))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
    }

    private var selectedRatio: Double {
        let total = Double(vm.result?.totalSize ?? 0)
        guard total > 0 else { return 0 }
        return min(1, Double(vm.selectedSize) / total)
    }

    // MARK: 分组切换
    private var groupSwitch: some View {
        HStack(spacing: 0) {
            groupTab("按类型", 0)
            groupTab("按 App", 1)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .animation(.easeOut(duration: 0.16), value: groupMode)
    }

    private func groupTab(_ title: String, _ value: Int) -> some View {
        // 不用 Button：整块矩形直接接管点击，滚动视图里也比 Button 的按压判定更跟手
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(groupMode == value ? Color(red: 0.01, green: 0.06, blue: 0.08) : Theme.sub)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(groupMode == value ? AnyShapeStyle(Theme.hGradient) : AnyShapeStyle(Color.clear))
            )
            .contentShape(Rectangle())
            .onTapGesture {
                guard groupMode != value else { return }
                groupMode = value
                UISelectionFeedbackGenerator().selectionChanged()
            }
    }

    // MARK: 按 App 分组列表
    private var appSection: some View {
        let buckets = vm.result?.appBuckets(minCount: 1) ?? []
        return VStack(spacing: 0) {
            if buckets.isEmpty {
                Text("这次没扫到能归属到具体 App 的内容")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
                    .padding(.vertical, 18)
            }
            ForEach(buckets) { b in
                Button { bucketShown = b } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Theme.accent.opacity(0.14))
                                .frame(width: 34, height: 34)
                            Image(systemName: b.owner.isEmpty ? "square.stack.3d.up" : "app.badge")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.accent)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(b.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(b.subtitle)
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.sub)
                                .lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(ByteFmt.string(b.totalSize))
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.sub)
                            let picked = b.items.reduce(Int64(0)) { $0 + (vm.isSelected($1) ? $1.size : 0) }
                            if picked > 0 {
                                Text("已选 \(ByteFmt.string(picked))")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.sub.opacity(0.6))
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if b.id != buckets.last?.id {
                    Divider().background(Theme.line).padding(.leading, 62)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
    }

    // MARK: 分类列表
    private var kindSection: some View {
        VStack(spacing: 0) {
            ForEach(ItemKind.allCases) { kind in
                let list = vm.result?.items(for: kind) ?? []
                if !list.isEmpty {
                    KindRow(kind: kind,
                            count: list.count,
                            size: vm.result?.size(for: kind) ?? 0,
                            ratio: (vm.result?.totalSize ?? 0) > 0
                                ? Double(vm.result?.size(for: kind) ?? 0) / Double(vm.result?.totalSize ?? 1)
                                : 0,
                            selected: vm.kindFullySelected(kind),
                            toggle: { vm.toggleKind(kind) },
                            open: { openKind(kind) })
                    if kind != ItemKind.allCases.last {
                        Divider().background(Theme.line).padding(.leading, 62)
                    }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
    }

    // MARK: 多版本包
    private func versionSection(groups: [ItemGroup]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 12))
                Text("同包多版本")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 4)

            ForEach(groups) { g in
                Button { openGroup(g) } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(g.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text("\(g.items.count) 个版本 · 最新 v\(g.newest?.versionString ?? "?")")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.sub)
                        }
                        Spacer()
                        Text(ByteFmt.string(g.totalSize))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.accent)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.sub.opacity(0.6))
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if g.id != groups.last?.id {
                    Divider().background(Theme.line).padding(.leading, 14)
                }
            }
            .padding(.bottom, 6)
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
    }

    // MARK: 底部操作条
    private var bottomBar: some View {
        VStack(spacing: 0) {
            if let risk = vm.selectedRiskNote {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.danger)
                        .padding(.top, 1)
                    Text(risk)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }

            HStack(spacing: 12) {
            Button { vm.exportReport() } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.sub)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            }
            .buttonStyle(.plain)
            .disabled(vm.result == nil)

            Button { trashActive = true } label: {
                Image(systemName: "trash.slash")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.sub)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            }
            .buttonStyle(.plain)

            Button { vm.selectDefaults() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.rays")
                        .font(.system(size: 13))
                    Text("智能勾选")
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.accent.opacity(0.5), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            Button { showDeleteConfirm = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: vm.selectedRiskNote == nil ? "trash" : "trash.slash")
                        .font(.system(size: 13))
                    Text(vm.selectedRiskNote == nil ? "清理" : "清理（有风险）")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(vm.selectedCount == 0 ? Theme.card : Theme.danger)
                )
            }
            .buttonStyle(.plain)
            .disabled(vm.selectedCount == 0)
        }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 8)
            }
        .background(.ultraThinMaterial)
    }
}

// MARK: - 分类行
// MARK: - 扫描报告预览（复制全文即可发出去，不依赖系统分享服务）
struct ReportView: View {
    let text: String
    let path: String
    @Environment(\.presentationMode) private var presentation
    @State private var copied = false

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 0) {
                    ScrollView {
                        Text(text)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.88))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub)
                        Text("已保存到 App 的 Documents")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.sub)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
            .navigationBarTitle("扫描报告", displayMode: .inline)
            .navigationBarItems(
                leading: Button("关闭") { presentation.wrappedValue.dismiss() }
                    .foregroundStyle(Theme.sub),
                trailing: Button(copied ? "已复制" : "复制全文") {
                    UIPasteboard.general.string = text
                    copied = true
                }
                .foregroundStyle(Theme.accent)
            )
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
    }
}

// MARK: - 氛围小动物：扫地小猫
/// 首页空闲态的活体装饰。纯 SwiftUI 矢量绘制，不用图片资源；
/// 位置/朝向/弹跳/眨眼/尾巴全部由 TimelineView 一个时间轴驱动，开销只有几十个路径。
struct MascotStage: View {
    /// 扫描中降到 20fps，省电也不跟扫描线程抢 CPU
    var fps: Double = 30
    /// 忙碌形态：走得更急、扫帚挥得更快，扫描进行中它也在干活
    var busy: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let span = max(0, w / 2 - 46)

            if reduceMotion {
                // 降低动态效果时保持静止，只留呼吸
                JiboCat(blink: false, tail: -0.35, broom: -0.15, hop: 0, squash: 1)
                    .frame(width: 92, height: 92)
                    .position(x: w / 2, y: geo.size.height - 46)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / max(8, fps))) { context in
                    let t = context.date.timeIntervalSince1970
                    let walkRate = busy ? 0.66 : 0.46
                    let beatRate = busy ? 5.4 : 3.4
                    let walk = CGFloat(sin(t * walkRate))        // 左右巡逻（两端自然减速）
                    let walkV = CGFloat(cos(t * walkRate))       // 朝向：按速度方向翻转
                    let hop = max(0, CGFloat(sin(t * beatRate))) // 只向上蹦，不往地下钻
                    let blinkPhase = t.truncatingRemainder(dividingBy: 3.6)
                    let blink = blinkPhase > 3.42                // 每 3.6s 眨一下
                    let tail = CGFloat(sin(t * (busy ? 6.2 : 4.4))) * 0.5
                    let broom = CGFloat(sin(t * beatRate + 0.9)) * (busy ? 0.5 : 0.35)

                    ZStack {
                        // 地面投影：跳起来时变小变淡
                        Ellipse()
                            .fill(Color.black.opacity(0.28))
                            .frame(width: 48 - hop * 10, height: 9 - hop * 2)
                            .blur(radius: 2.5)
                            .position(x: w / 2 + walk * span,
                                      y: geo.size.height - 9)

                        JiboCat(blink: blink,
                                tail: tail,
                                broom: broom + (hop > 0.2 ? 0.25 : 0),
                                hop: hop,
                                squash: 1 - 0.06 * hop)
                            .frame(width: 92, height: 92)
                            // 朝向：向左走时整体镜像（含扫帚）
                            .scaleEffect(x: walkV >= 0 ? 1 : -1, y: 1)
                            .rotationEffect(.degrees(Double(walkV) * -3 + Double(hop) * 2))
                            .position(x: w / 2 + walk * span,
                                      y: geo.size.height - 44 - hop * 9)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// 小猫本体。坐标基准 100×100，内部全部用相对偏移，外面用 frame 缩放。
struct JiboCat: View {
    var blink: Bool
    var tail: CGFloat
    var broom: CGFloat
    var hop: CGFloat
    var squash: CGFloat

    private let fur   = Color(red: 0.93, green: 0.97, blue: 0.96)
    private let shade = Color(red: 0.74, green: 0.86, blue: 0.86)
    private let ink   = Color(red: 0.05, green: 0.12, blue: 0.16)
    private let blush = Color(red: 0.98, green: 0.55, blue: 0.58)
    private let wood  = Color(red: 0.86, green: 0.62, blue: 0.35)

    var body: some View {
        ZStack {
            // 尾巴
            Capsule()
                .fill(shade)
                .frame(width: 30, height: 9)
                .rotationEffect(.degrees(Double(tail) * 46), anchor: .leading)
                .offset(x: 26, y: 6)

            // 身子
            Ellipse()
                .fill(LinearGradient(colors: [fur, shade],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 52, height: 40)
                .scaleEffect(x: 1, y: squash, anchor: .bottom)
                .offset(y: 12)

            // 小爪子
            HStack(spacing: 10) {
                Capsule().fill(fur).frame(width: 12, height: 9)
                Capsule().fill(fur).frame(width: 12, height: 9)
            }
            .offset(y: 28)

            // 扫帚（举在右侧，节奏性地扫地）
            ZStack {
                Capsule()
                    .fill(wood)
                    .frame(width: 4, height: 40)
                    .offset(y: -8)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Theme.accent)
                    .frame(width: 16, height: 12)
                    .offset(y: 16)
            }
            .rotationEffect(.degrees(Double(broom) * 26), anchor: .bottom)
            .offset(x: 32, y: 2)

            // 头
            ZStack {
                // 耳朵
                ForEach([-1, 1], id: \.self) { side in
                    EarShape()
                        .fill(shade)
                        .frame(width: 20, height: 17)
                        .rotationEffect(.degrees(Double(side) * 16))
                        .offset(x: CGFloat(side) * 13, y: -17)
                }
                Circle()
                    .fill(LinearGradient(colors: [fur, fur],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 44, height: 44)

                // 眼睛
                HStack(spacing: 11) {
                    eye
                    eye
                }
                .offset(y: -1)

                // 腮红
                HStack(spacing: 24) {
                    Ellipse().fill(blush.opacity(0.75)).frame(width: 7, height: 4)
                    Ellipse().fill(blush.opacity(0.75)).frame(width: 7, height: 4)
                }
                .offset(y: 9)

                // 鼻子
                Triangle().fill(blush)
                    .frame(width: 6, height: 4)
                    .rotationEffect(.degrees(180))
                    .offset(y: 6)
            }
            .offset(y: -14 + hop * -1.5)
        }
    }

    private var eye: some View {
        Capsule()
            .fill(ink)
            .frame(width: 6, height: blink ? 1.6 : 9)
            .animation(.easeInOut(duration: 0.08), value: blink)
    }
}

struct EarShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY),
                       control: CGPoint(x: r.maxX, y: r.minY + r.height * 0.55))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY),
                       control: CGPoint(x: r.midX, y: r.maxY - r.height * 0.15))
        p.closeSubpath()
        return p
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - 回收站
struct TrashView: View {
    @ObservedObject var vm: ScanViewModel
    @Environment(\.presentationMode) private var presentation

    var body: some View {
        ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if vm.trashLoading && vm.trashEntries.isEmpty {
                            VStack(spacing: 10) {
                                ProgressView().scaleEffect(0.9)
                                Text("正在读取回收站…")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.sub)
                            }
                            .padding(.top, 80)
                        } else if vm.trashEntries.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: vm.trashBroken ? "exclamationmark.triangle" : "trash.slash")
                                    .font(.system(size: 40, weight: .thin))
                                    .foregroundStyle(vm.trashBroken ? Theme.danger : Theme.sub)
                                Text(vm.trashBroken ? "回收站索引读不出来" : "回收站是空的")
                                    .font(.system(size: 14))
                                    .foregroundStyle(vm.trashBroken ? Theme.danger : Theme.sub)
                                if vm.trashBroken {
                                    Text("文件还在回收站目录里，可以按目录重建记录；原位置信息已丢失，恢复会放到「文稿/JiboCleaner-恢复」。")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.sub)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 30)
                                    Button { vm.rebuildTrashIndex() } label: {
                                        Text(vm.trashBusy ? "正在重建…" : "从目录重建回收站")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Color(red: 0.01, green: 0.06, blue: 0.08))
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 10)
                                            .background(Capsule().fill(Theme.hGradient))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(vm.trashBusy)
                                }
                            }
                            .padding(.top, 80)
                        } else {
                            HStack {
                                Text("\(vm.trashEntries.count) 项 · \(ByteFmt.string(vm.trashBytes))")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Button("全部恢复") { vm.restoreAll() }
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(vm.trashBusy ? Theme.sub : Theme.accent2)
                                    .disabled(vm.trashBusy)
                                Text("·")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.sub)
                                Button("全部清空") { vm.emptyTrash() }
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(vm.trashBusy ? Theme.sub : Theme.danger)
                                    .disabled(vm.trashBusy)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))

                            if vm.trashBusy {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .scaleEffect(0.7)
                                    Text(vm.trashProgress)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.accent)
                                    Spacer()
                                }
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                            }

                            ForEach(vm.trashEntries) { e in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(e.label.isEmpty ? e.name : e.label)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(e.original)
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(Theme.sub)
                                            .lineLimit(1)
                                        Text("\(ByteFmt.string(e.size)) · \(e.kind)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.accent)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button("恢复") { vm.restore(e) }
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(vm.trashBusy ? Theme.sub : Theme.accent2)
                                        .disabled(vm.trashBusy)
                                }
                                .padding(12)
                                .contextMenu {
                                    Button { vm.restore(e) } label: { Label("恢复", systemImage: "arrow.uturn.backward") }
                                    Button(role: .destructive) { vm.deleteTrashEntry(e) } label: { Label("彻底删除", systemImage: "trash") }
                                    Button { vm.dropTrashEntry(e) } label: { Label("移除记录", systemImage: "minus.circle") }
                                }
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationBarTitle("回收站", displayMode: .inline)
        .onAppear { vm.loadTrashAsync() }
        .preferredColorScheme(.dark)
    }
}

struct KindRow: View {
    let kind: ItemKind
    let count: Int
    let size: Int64
    /// 占本次扫描总量的比例（0…1），用来画下面那条细占比条
    var ratio: Double = 0
    let selected: Bool
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? Theme.accent : Theme.sub.opacity(0.6))
            }
            .buttonStyle(.plain)

            Button(action: open) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(hex: kind.tint).opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: kind.icon)
                            .font(.system(size: 15))
                            .foregroundStyle(Color(hex: kind.tint))
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(kind.rawValue)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                        HStack(spacing: 6) {
                            Text("\(count) 项")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.sub)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Theme.track)
                                    Capsule()
                                        .fill(LinearGradient(colors: [Color(hex: kind.tint), Color(hex: kind.tint).opacity(0.65)],
                                                             startPoint: .leading, endPoint: .trailing))
                                        .frame(width: max(3, geo.size.width * CGFloat(min(1, max(0, ratio)))))
                                }
                            }
                            .frame(height: 4)
                            .frame(maxWidth: 90)
                        }
                    }

                    Spacer()

                    Text(ByteFmt.string(size))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.sub.opacity(0.6))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
    }
}

// MARK: - 分类简称（扫描页胶囊）
extension ItemKind {
    var shortName: String {
        switch self {
        case .ipa: return "IPA"
        case .deb: return "DEB"
        case .orphan: return "孤儿容器"
        case .zombie: return "残留插件"
        case .pluginResidue: return "插件残留"
        case .appResidue: return "App 残留"
        case .apt: return "dpkg"
        case .appCache: return "App 缓存"
        case .sysCache: return "系统缓存"
        case .log: return "日志"
        case .temp: return "临时"
        case .junk: return "垃圾"
        case .dup: return "重复"
        case .bigFile: return "大文件"
        case .similarPhoto: return "相似图"
        case .empty: return "空文件"
        }
    }
}

// MARK: - 字节格式化
enum ByteFmt {
    /// 紧凑写法：487K / 1.2M / 12G
    static func short(_ b: Int64) -> String {
        if b <= 0 { return "0" }
        let kb = Double(b) / 1024.0
        if kb < 1000 { return String(format: "%.0fK", kb) }
        let mb = kb / 1024.0
        if mb < 1000 { return mb < 10 ? String(format: "%.1fM", mb) : String(format: "%.0fM", mb) }
        let gb = mb / 1024.0
        return gb < 10 ? String(format: "%.2fG", gb) : String(format: "%.1fG", gb)
    }

    static func string(_ b: Int64) -> String {
        if b <= 0 { return "0 B" }
        if b < 1024 { return "\(b) B" }
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useKB, .useMB, .useGB]
        return f.string(fromByteCount: b)
    }
}

extension Color {
    init(hex: String) {
        var h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        if h.count == 3 {
            var doubled = ""
            for c in h { doubled.append(c); doubled.append(c) }
            h = doubled
        }
        var v: UInt64 = 0
        Foundation.Scanner(string: h).scanHexInt64(&v)
        let r = Double((v >> 16) & 0xFF) / 255
        let g = Double((v >> 8) & 0xFF) / 255
        let b = Double(v & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - 清理历史（趋势图）
struct HistoryView: View {
    @ObservedObject var vm: ScanViewModel
    @Environment(\.dismiss) private var dismiss

    private var maxDay: Int64 {
        max(1, vm.lastSeven.map { $0.1 }.max() ?? 1)
    }

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        summaryCard
                        weekCard
                        if vm.history.isEmpty {
                            Text("还没有清理记录。清理一次后这里会出现趋势。")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.sub)
                                .padding(.top, 30)
                        } else {
                            ForEach(vm.history) { rec in
                                recordRow(rec)
                            }
                        }
                        Color.clear.frame(height: 20)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
            }
            .navigationBarTitle("清理历史", displayMode: .inline)
            .navigationBarItems(trailing: Button("关闭") { dismiss() }
                                    .foregroundStyle(Theme.accent))
        }
        .navigationViewStyle(.stack)
        .onAppear { vm.reloadHistory() }
    }

    private var summaryCard: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle()
                    .stroke(Theme.track, lineWidth: 9)
                    .frame(width: 92, height: 92)
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(Theme.ringGradient, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .frame(width: 92, height: 92)
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 1) {
                    Text("\(vm.history.count)")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textGradient)
                    Text("次清理")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.sub)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(ByteFmt.string(vm.allFreed))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textGradient)
                Text("累计释放空间")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
                Text("本周 \(ByteFmt.string(vm.weekFreed))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.accent)
            }
            Spacer()
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Theme.card)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(Theme.line, lineWidth: 1)))
    }

    private var weekCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("近 7 天")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(vm.lastSeven.enumerated()), id: \.offset) { idx, pair in
                    let h = pair.1 <= 0 ? 4.0 : max(6.0, 96.0 * Double(pair.1) / Double(maxDay))
                    VStack(spacing: 6) {
                        Text(pair.1 <= 0 ? "—" : ByteFmt.short(pair.1))
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.sub)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(pair.1 <= 0 ? AnyShapeStyle(Theme.track) : AnyShapeStyle(Theme.hGradient))
                            .frame(height: h)
                        Text(Self.dayLabel(pair.0))
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.sub)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 140, alignment: .bottom)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Theme.card)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(Theme.line, lineWidth: 1)))
    }

    private static func dayLabel(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "E"
        f.locale = Locale(identifier: "zh_CN")
        return f.string(from: d)
    }

    private func recordRow(_ rec: CleanRecord) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.accent.opacity(0.15))
                    .frame(width: 38, height: 38)
                Image(systemName: "sparkles")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.stamp(rec.date))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                Text(rec.kindItems.prefix(2).map { "\($0.0.shortName) \(ByteFmt.short($0.1))" }.joined(separator: " · "))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.sub)
                    .lineLimit(1)
            }
            Spacer()
            Text("+\(ByteFmt.string(rec.bytes))")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.accent)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.card)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Theme.line, lineWidth: 1)))
    }

    private static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: d)
    }
}

// MARK: - 白名单
struct WhitelistView: View {
    @ObservedObject var vm: ScanViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var input: String = ""

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 14) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.accent)
                            .padding(.top, 3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("微信已永久锁定")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("com.tencent.xin 及其容器、缓存、AppGroup 一律不扫、不显示、不可删，也不受这里增删影响。")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.accent.opacity(0.3), lineWidth: 1))
                    .padding(.horizontal, 16)

                    HStack(spacing: 8) {
                        TextField("输入要保护的绝对路径，如 /var/mobile/Media/DCIM", text: $input)
                            .font(.system(size: 13))
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(Theme.card))
                            .foregroundStyle(.white)
                        Button {
                            vm.addWhitelist(input)
                            input = ""
                        } label: {
                            Text("加入")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color(red: 0.01, green: 0.06, blue: 0.08))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .fill(Theme.hGradient))
                        }
                    }
                    .padding(.horizontal, 16)

                    Text("白名单里的路径及其子目录永远不会出现在扫描结果里，也不会被删除。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                        .padding(.horizontal, 20)

                    if vm.whitelist.isEmpty {
                        Spacer()
                        Text("还没有受保护的路径")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                        Spacer()
                    } else {
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(vm.whitelist, id: \.self) { p in
                                    HStack(spacing: 10) {
                                        Image(systemName: "shield.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.accent)
                                        Text(p)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.white.opacity(0.85))
                                            .lineLimit(2)
                                        Spacer()
                                        Button {
                                            vm.removeWhitelist(p)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 15))
                                                .foregroundStyle(Theme.sub)
                                        }
                                    }
                                    .padding(11)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .fill(Theme.card))
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
                .padding(.top, 10)
            }
            .navigationBarTitle("保护名单", displayMode: .inline)
            .navigationBarItems(trailing: Button("关闭") { dismiss() }
                                    .foregroundStyle(Theme.accent))
        }
        .navigationViewStyle(.stack)
        .onAppear { vm.reloadWhitelist() }
    }
}

// MARK: - 运行环境
struct EnvView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [(String, String)] = []
    @State private var repairDone = false

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                            HStack(alignment: .top, spacing: 10) {
                                Text(r.0)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.sub)
                                    .frame(width: 96, alignment: .leading)
                                Text(r.1)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(Theme.card))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
            }
            .navigationBarTitle("运行环境", displayMode: .inline)
            .safeAreaInset(edge: .bottom) {
                Button {
                    ScanEngine.ensureAptSkeleton()
                    rows = EnvSnapshot.load()
                    repairDone = true
                } label: {
                    Text(repairDone ? "软件源环境已修复" : "修复软件源环境（重建 apt 目录）")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 0.01, green: 0.06, blue: 0.08))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.hGradient))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .navigationBarItems(trailing: Button("关闭") { dismiss() }
                                    .foregroundStyle(Theme.accent))
        }
        .navigationViewStyle(.stack)
        .onAppear { rows = EnvSnapshot.load() }
    }
}

/// 越狱环境快照：这些是排查「扫不到 / 删不掉」时最需要的几个事实
struct EnvSnapshot {
    static func load() -> [(String, String)] {
        let fm = FileManager.default
        var out: [(String, String)] = []

        let dev = UIDevice.current
        out.append(("系统", "\(dev.systemName) \(dev.systemVersion)"))
        out.append(("机型", dev.model + " (" + Self.machineName() + ")"))

        let jb = ScanEngine.jbRoot
        out.append(("越狱根", jb ?? "无（未检测到 /var/jb）"))
        let scheme: String
        if let j = jb {
            if j.contains("roothide") || fm.fileExists(atPath: j + "/.installed_roothide") {
                scheme = "隐根 RootHide"
            } else if fm.fileExists(atPath: j + "/.procursus_strapped") {
                scheme = "无根 rootless（Dopamine）"
            } else {
                scheme = "无根 / 未知前缀"
            }
        } else {
            scheme = fm.fileExists(atPath: "/usr/lib/TweakInject") ? "有根 rootful" : "无越狱环境"
        }
        out.append(("越狱方式", scheme))

        let dirs = ScanEngine.existingTweakDirs()
        out.append(("插件目录", dirs.isEmpty ? "未找到" : "\(dirs.count) 处\n" + dirs.joined(separator: "\n")))

        var dpkgPaths = ["/var/lib/dpkg/status", "/var/jb/var/lib/dpkg/status"]
        if let j = jb { dpkgPaths.append(j + "/var/lib/dpkg/status") }
        var pkgs: [String: String] = [:]
        for p in dpkgPaths {
            guard let txt = try? String(contentsOfFile: p, encoding: .utf8) else { continue }
            var name = "", ver = ""
            for line in txt.split(separator: "\n") {
                if line.hasPrefix("Package: ") { name = String(line.dropFirst(9)); ver = "" }
                else if line.hasPrefix("Version: ") { ver = String(line.dropFirst(9)) }
                else if line.isEmpty, !name.isEmpty { pkgs[name] = ver; name = "" }
            }
            if !name.isEmpty { pkgs[name] = ver }
            break
        }
        out.append(("已装 deb", "\(pkgs.count) 个"))
        out.append(("ellekit", pkgs["ellekit"].map { "已装 \($0)" }
                        ?? (fm.fileExists(atPath: (jb ?? "") + "/usr/lib/libellekit.dylib") ? "有 libellekit" : "未检测到")))

        if let size = Self.diskFree() {
            out.append(("可用空间", ByteFmt.string(size)))
        }
        out.append(("本 App", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"))
        return out
    }

    static func diskFree() -> Int64? {
        let url = URL(fileURLWithPath: "/")
        if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let c = v.volumeAvailableCapacityForImportantUsage, c > 0 {
            return Int64(c)
        }
        if let a = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
           let n = a[.systemFreeSize] as? NSNumber { return n.int64Value }
        return nil
    }

    static func machineName() -> String {
        var info = utsname()
        uname(&info)
        let m = withUnsafeBytes(of: &info.machine) { raw -> String in
            let bytes = raw.prefix(while: { $0 != 0 })
            return String(bytes: bytes, encoding: .utf8) ?? ""
        }
        return m.isEmpty ? "?" : m
    }
}


// MARK: - 更新内容弹窗
struct WhatsNewView: View {
    let notes: [ReleaseNote]
    let close: () -> Void

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                Text("更新内容")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Text("v\(Changelog.currentVersion)")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textGradient)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(Theme.card))
                            }
                            Text("每次更新后首次打开会弹一次，也能在首页「更新内容」回看。")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(.top, 18)

                        ForEach(notes) { note in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 6) {
                                    Text("v\(note.version)")
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.accent)
                                    Text(note.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                ForEach(note.items, id: \.self) { line in
                                    HStack(alignment: .top, spacing: 8) {
                                        Circle()
                                            .fill(Theme.accent.opacity(0.85))
                                            .frame(width: 5, height: 5)
                                            .padding(.top, 6)
                                        Text(line)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.white.opacity(0.86))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(Theme.card)
                                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                        .stroke(Theme.line, lineWidth: 1)))
                        }
                        Color.clear.frame(height: 8)
                    }
                    .padding(.horizontal, 16)
                }

                Button {
                    Changelog.markSeen()
                    close()
                } label: {
                    Text("知道了")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(red: 0.01, green: 0.06, blue: 0.08))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.hGradient))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
        .onDisappear { Changelog.markSeen() }
    }
}

// MARK: - 扫描中的环上吉祥物：进度到哪，它就走到哪
struct RingMascot: View {
    var fraction: Double
    var paused: Bool
    var diameter: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                cat(angle: -90 + 360 * min(1, max(0, fraction)), t: 0, hop: 0, blink: false)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
                    let t = ctx.date.timeIntervalSince1970
                    let f = min(1, max(0, fraction))
                    let blinkPhase = t.truncatingRemainder(dividingBy: 3.4)
                    cat(angle: -90 + 360 * f,
                        t: t,
                        hop: paused ? 0 : max(0, CGFloat(sin(t * 5.2))) * 0.7,
                        blink: !paused && blinkPhase > 3.24)
                }
            }
        }
        .frame(width: diameter + 46, height: diameter + 46)
        .allowsHitTesting(false)
    }

    private func cat(angle: Double, t: Double, hop: CGFloat, blink: Bool) -> some View {
        let rad = angle * .pi / 180
        let r = diameter / 2 + 14
        let tail = CGFloat(sin(t * 4.6)) * 0.45
        let broom = CGFloat(sin(t * 5.2 + 0.9)) * 0.35
        return JiboCat(blink: blink, tail: tail, broom: broom, hop: hop, squash: 1 - 0.05 * hop)
            .frame(width: 48, height: 48)
            // 头朝切线方向，像贴着环边跑
            .rotationEffect(.degrees(angle + 90))
            .offset(x: CGFloat(cos(rad)) * r, y: CGFloat(sin(rad)) * r)
            .shadow(color: Theme.accent.opacity(0.35), radius: 6, y: 0)
    }
}

// MARK: - 环内清扫粒子：碎屑被吸向圆心
struct CleanParticles: View {
    var diameter: CGFloat
    var active: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion || !active {
                Color.clear
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 15)) { ctx in
                    Canvas { gc, size in
                        let t = ctx.date.timeIntervalSince1970
                        let cx = size.width / 2, cy = size.height / 2
                        let outer = size.width / 2 - 12
                        let inner = outer * 0.56
                        for i in 0..<14 {
                            let phase = (t * 0.42 + Double(i) * 0.0714).truncatingRemainder(dividingBy: 1)
                            let radius = outer - (outer - inner) * CGFloat(phase)
                            let base = Double(i) * 137.5
                            let angle = (base + phase * 46) * .pi / 180
                            let r = radius
                            let x = cx + CGFloat(cos(angle)) * r
                            let y = cy + CGFloat(sin(angle)) * r
                            let alpha = sin(phase * Double.pi) * 0.55
                            let dot = CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)
                            gc.fill(Path(ellipseIn: dot), with: .color(Theme.accent.opacity(alpha)))
                        }
                    }
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .allowsHitTesting(false)
    }
}

// MARK: - 单个 App 的清理项
struct AppBucketView: View {
    let bucket: AppBucket
    @ObservedObject var vm: ScanViewModel
    @Environment(\.presentationMode) private var presentation
    @State private var toast = ""

    private var items: [ScanItem] { bucket.items.sorted { $0.size > $1.size } }

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 12) {
                        header
                        ForEach(items) { item in
                            ItemRow(item: item,
                                    selected: vm.isSelected(item),
                                    locked: ScanEngine.isDeletionProtected(item),
                                    toggle: { vm.toggle(item) },
                                    reveal: { vm.reveal(item) },
                                    filza: {
                                        FilzaBridge.open(item.path) { ok in
                                            if !ok { UIPasteboard.general.string = item.path; toast = " Filza 打不开，路径已复制" }
                                        }
                                    })
                            .padding(.horizontal, 12)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                }
            }
            .navigationBarTitle(bucket.title, displayMode: .inline)
            .navigationBarItems(trailing: Button("关闭") { presentation.wrappedValue.dismiss() }
                                    .foregroundStyle(Theme.accent))
            .overlay(alignment: .top) {
                if !toast.isEmpty {
                    Text(toast)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(red: 0.01, green: 0.06, blue: 0.08))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Theme.accent))
                        .padding(.top, 4)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ByteFmt.string(bucket.totalSize))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textGradient)
                Text("\(bucket.items.count) 项")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                Spacer()
                Button { vm.toggleAll(bucket.items) } label: {
                    let allOn = bucket.items.allSatisfy { vm.isSelected($0) }
                    Text(allOn ? "取消全选" : "全选")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().stroke(Theme.accent.opacity(0.5), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            Text(bucket.owner.isEmpty
                 ? (bucket.kindLabel.isEmpty
                    ? "这些内容找不到归属 App，通常是共享缓存、下载包或系统临时文件"
                    : "不属于任何 App 的\(bucket.kindLabel)，通常来自下载、分享或系统临时文件")
                 : "bundle id：\(bucket.owner)")
                .font(.system(size: 10))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }
}
