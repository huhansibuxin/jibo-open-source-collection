import Foundation

// MARK: - 分类

enum ItemKind: String, CaseIterable, Identifiable, Hashable {
    case ipa      = "IPA / TIPA 安装包"
    case deb      = "DEB 插件包"
    case orphan   = "孤儿容器"
    case zombie   = "残留插件配置"
    case pluginResidue = "插件残留文件"
    case appResidue = "App 卸载残留"
    case apt      = "dpkg 缓存"
    case appCache = "App 缓存"
    case sysCache = "系统缓存"
    case log      = "日志 / 崩溃"
    case temp     = "临时文件"
    case junk     = "垃圾文件"
    case dup      = "重复文件"
    case bigFile  = "大文件"
    case similarPhoto = "相似图片"
    case empty    = "空文件"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .ipa: return "shippingbox.fill"
        case .deb: return "puzzlepiece.extension.fill"
        case .orphan: return "person.crop.circle.badge.questionmark"
        case .zombie: return "bandage.fill"
        case .pluginResidue: return "puzzlepiece"
        case .appResidue: return "app.badge"
        case .apt: return "tray.full.fill"
        case .appCache: return "internaldrive.fill"
        case .sysCache: return "gearshape.2.fill"
        case .log: return "doc.text.fill"
        case .temp: return "clock.arrow.circlepath"
        case .junk: return "trash.fill"
        case .dup: return "doc.on.doc.fill"
        case .bigFile: return "arrow.up.right.square.fill"
        case .similarPhoto: return "photo.on.rectangle.angled"
        case .empty: return "square.dashed"
        }
    }

    var tint: String {
        switch self {
        case .ipa: return "3B82F6"
        case .deb: return "A855F7"
        case .orphan: return "F97316"
        case .zombie: return "EAB308"
        case .pluginResidue: return "F97316"
        case .appResidue: return "A78BFA"
        case .apt: return "06B6D4"
        case .appCache: return "F59E0B"
        case .sysCache: return "0EA5E9"
        case .log: return "EF4444"
        case .temp: return "14B8A6"
        case .junk: return "6B7280"
        case .dup: return "EC4899"
        case .bigFile: return "84CC16"
        case .similarPhoto: return "38BDF8"
        case .empty: return "9CA3AF"
        }
    }

    /// 只有能重建、且删了不影响排障的类别默认勾选。ipa / deb / 缓存 / 重复文件默认不勾。
    var defaultSelected: Bool {
        switch self {
        case .temp, .junk, .empty, .zombie, .apt: return true
        // 孤儿容器一旦误判，删的就是某个 App 的全部数据（甚至 App 本身打不开），一律默认不勾
        case .orphan: return false
        case .ipa, .deb, .appCache, .sysCache, .log, .dup, .bigFile: return false
        case .appResidue, .similarPhoto: return false
        // 插件残留靠名称推断，可能误判（有的插件 dylib 与 bundle 不同名），一律不默认勾选
        case .pluginResidue: return false
        }
    }

    var note: String {
        switch self {
        case .ipa: return "IPA/TIPA App 安装包，删了要重新找。只列不选。"
        case .deb: return "已装/备用的插件包，删了要从源重下。只列不选。"
        case .orphan: return "App 已卸载，数据容器还留着。内含 Documents 与偏好，删后该 App 的存档、登录态全部消失；删前请先看容器里的文件名确认不是还在用的 App。"
        case .zombie: return "插件 dylib 已不存在，只剩过滤器 plist 留在 DynamicLibraries 里。"
        case .pluginResidue: return "孤立 dylib（没有滤镜 plist，不会被加载）、残留设置面板、失效设置入口。按名称推断，删前请确认插件确已卸载。"
        case .apt: return "apt 下载的 deb 缓存与软件源索引。只删文件，lists / archives 目录与 partial 一律保留，Sileo 不会因此打不开。"
        case .appCache: return "App 的 Library/Caches，删了 App 会自己重建。"
        case .sysCache: return "系统与用户缓存目录，重启后重建。"
        case .log: return "日志、崩溃报告 .ips/.crash，删了无法回溯。默认不勾。"
        case .temp: return "tmp/ 下的临时文件，进程退出即失效。"
        case .junk: return ".DS_Store、.pyc、.o、.orig 等编译与编辑器残留。"
        case .dup: return "内容完全相同的多份副本，同组只保留最新一份。"
        case .bigFile: return "单个文件超过 300MB 且不属于上面任何类别。占用的大头往往在这里，默认不勾，看清路径再删。"
        case .appResidue: return "App 已卸载，但偏好文件 / 缓存目录 / 界面状态还留着。系统 App（com.apple.*）不会列入。"
        case .similarPhoto: return "画面几乎相同的照片（连拍、重复保存、截图与转发留档），按相似度归组，同组保留最大最新的一张。删后相册里会留空位（照片库索引仍在），确认真不需要再删。"
        case .empty: return "0 字节文件。"
        }
    }
}

struct ScanItem: Identifiable, Hashable {
    let id = UUID()
    let path: String
    let size: Int64
    let kind: ItemKind
    let mtime: Date
    var groupKey: String = ""
    var displayName: String = ""
    var subtitle: String = ""
    /// 解析出的版本号（仅 ipa / deb），用于「同包多版本」按版本判新旧
    var versionString: String = ""
    /// 归属 App 的 bundle id（空 = 共享/系统，不属于某个 App）
    var owner: String = ""
    var url: URL { URL(fileURLWithPath: path) }
    static func == (a: ScanItem, b: ScanItem) -> Bool { a.path == b.path && a.size == b.size }
    func hash(into h: inout Hasher) { h.combine(path); h.combine(size) }
}

struct ItemGroup: Identifiable, Hashable {
    let id = UUID()
    let kind: ItemKind
    let key: String
    var title: String
    var items: [ScanItem]
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

    /// 按版本号判最新，同版本再比 mtime。只按 mtime 会把重下过的旧版误当最新。
    var newest: ScanItem? {
        guard let first = items.first else { return nil }
        return items.dropFirst().reduce(first) { best, cur in
            VersionCompare.newer(cur, than: best) ? cur : best
        }
    }

    var olderItems: [ScanItem] {
        guard let n = newest else { return [] }
        return items.filter { $0.path != n.path }
            .sorted { VersionCompare.newer($0, than: $1) }
    }
}

// MARK: - 版本比较（dpkg 风格，兼容 1.2.3 这种 CFBundle 版本）

enum VersionCompare {
    static func newer(_ a: ScanItem, than b: ScanItem) -> Bool {
        let c = compare(a.versionString, b.versionString)
        if c != 0 { return c > 0 }
        return a.mtime > b.mtime
    }

    static func compare(_ x: String, _ y: String) -> Int {
        let xe = splitEpoch(x)
        let ye = splitEpoch(y)
        if xe.0 != ye.0 { return xe.0 < ye.0 ? -1 : 1 }
        let a = chunks(xe.1)
        let b = chunks(ye.1)
        let n = max(a.count, b.count)
        var i = 0
        while i < n {
            let l = i < a.count ? a[i] : ""
            let r = i < b.count ? b[i] : ""
            if l != r {
                let c = cmpChunk(l, r)
                if c != 0 { return c }
            }
            i += 1
        }
        return 0
    }

    private static func splitEpoch(_ s: String) -> (Int, String) {
        if let i = s.firstIndex(of: ":"), let e = Int(s[s.startIndex..<i]) {
            return (e, String(s[s.index(after: i)...]))
        }
        return (0, s)
    }

    /// 切成「数字块 / 文本块」，分隔符 -._+ 丢弃，~ 单独成块（预发布，最小）
    private static func chunks(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var curDigit = false
        for ch in s {
            if ch == "~" {
                if !cur.isEmpty { out.append(cur); cur = "" }
                out.append("~")
                continue
            }
            if ch == "-" || ch == "." || ch == "_" || ch == "+" {
                if !cur.isEmpty { out.append(cur); cur = "" }
                continue
            }
            let isDigit = ch.isNumber
            if !cur.isEmpty && isDigit != curDigit {
                out.append(cur)
                cur = ""
            }
            cur.append(ch)
            curDigit = isDigit
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    private static func cmpChunk(_ a: String, _ b: String) -> Int {
        if a == "~" || b == "~" {
            if a == b { return 0 }
            return a == "~" ? -1 : 1
        }
        let ad = a.first?.isNumber ?? false
        let bd = b.first?.isNumber ?? false
        if ad && bd {
            let ai = String(a.drop { $0 == "0" })
            let bi = String(b.drop { $0 == "0" })
            if ai.count != bi.count { return ai.count < bi.count ? -1 : 1 }
            if ai == bi { return 0 }
            return ai < bi ? -1 : 1
        }
        if ad != bd { return ad ? 1 : -1 }
        if a == b { return 0 }
        return a < b ? -1 : 1
    }
}

/// 扫描档位：极速只走「装了东西的地方」，全盘走整盘
enum ScanMode: String, CaseIterable, Identifiable {
    case fast, full
    var id: String { rawValue }
    var title: String { self == .fast ? "极速" : "全盘" }
    var hint: String {
        self == .fast
            ? "只扫 App 容器、下载、文稿、缓存与 dpkg 区，通常 20～60 秒"
            : "整盘遍历，含越狱分区与所有目录，耗时长但最彻底"
    }
    var config: ScanConfig { self == .fast ? .fast : .default }
}

struct ScanConfig {
    var roots: [String]
    var kinds: Set<ItemKind>
    var minSize: Int64 = 0
    var maxDepth: Int = 24
    var detectDuplicates: Bool = true
    /// 相似图片比对（只在全盘档开启，要读相册缩略图）
    var detectSimilarPhotos: Bool = false
    /// 增量扫描：上次确认「整棵子树零命中」且 mtime 未变就整块跳过
    var useIncremental: Bool = true

    static var `default`: ScanConfig {
        ScanConfig(roots: ["/"], kinds: Set(ItemKind.allCases), maxDepth: 24,
                   detectSimilarPhotos: true)
    }

    /// 极速档：只枚举会产生清理物的根，跳过系统树与相册
    static var fast: ScanConfig {
        ScanConfig(roots: [
            "/private/var/mobile/Containers/Data/Application",
            "/private/var/mobile/Documents",
            "/private/var/mobile/Downloads",
            "/private/var/mobile/Media/Downloads",
            "/private/var/mobile/Library/Mobile Documents",
            "/private/var/mobile/Library/Logs",
            "/private/var/mobile/Library/Caches",
            "/var/jb/var/mobile/Documents",
            "/var/jb/Library/MobileSubstrate/DynamicLibraries"
        ], kinds: Set(ItemKind.allCases), maxDepth: 6, detectDuplicates: false)
    }
}

// MARK: - 回收站（删除可撤销）
struct TrashEntry: Codable, Identifiable {
    var id: String { trashed }
    var name: String
    /// 人能看懂的名字：orphan 是 bundle id，deb 是包名；旧索引用空串，reload 时自动补
    var label: String = ""
    var original: String
    var trashed: String
    var size: Int64
    var date: Date
    var kind: String

    /// 手写解码：老索引里没有 label 字段，合成解码会整条失败、把回收站记录清零
    init(name: String, label: String = "", original: String, trashed: String,
         size: Int64, date: Date, kind: String) {
        self.name = name
        self.label = label
        self.original = original
        self.trashed = trashed
        self.size = size
        self.date = date
        self.kind = kind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        original = try c.decode(String.self, forKey: .original)
        trashed = try c.decode(String.self, forKey: .trashed)
        size = try c.decode(Int64.self, forKey: .size)
        date = try c.decode(Date.self, forKey: .date)
        kind = try c.decode(String.self, forKey: .kind)
    }
}

final class TrashStore {
    static let shared = TrashStore()

    private let fm = FileManager.default
    private let base = "/private/var/mobile/Library/JiboCleaner/trash"
    private(set) var entries: [TrashEntry] = []

    private var indexURL: URL {
        URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("index.json")
    }

    /// 串行队列：索引读写全部回到后台，主线程绝不碰磁盘
    private let queue = DispatchQueue(label: "jibo.trash.store")

    init() {}

    /// 后台读索引，结果回主线程。条目再多也不会卡住界面
    func reloadAsync(_ done: @escaping ([TrashEntry], Int64, IndexState) -> Void) {
        queue.async {
            self.reload()
            let e = self.entries
            let b = self.totalBytes
            let st = self.indexState
            DispatchQueue.main.async { done(e, b, st) }
        }
    }

    /// 索引状态：UI 靠它区分「真的空」和「索引读坏了」
    enum IndexState { case ok, missing, repaired, broken }
    private(set) var indexState: IndexState = .ok

    private var labelMarkPath: String { base + "/.labels-v1" }

    func reload() {
        guard let d = try? Data(contentsOf: indexURL) else {
            entries = []
            indexState = fm.fileExists(atPath: base) ? .broken : .missing
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970

        if let list = try? dec.decode([TrashEntry].self, from: d) {
            entries = list
            indexState = .ok
        } else {
            // 逐条抢救：以前是一整表 decode，一条旧记录少个字段就整表清零，
            // 用户看到的就是「回收站空了、也没法恢复」。
            var recovered: [TrashEntry] = []
            if let raw = (try? JSONSerialization.jsonObject(with: d)) as? [Any] {
                for obj in raw {
                    guard JSONSerialization.isValidJSONObject(obj),
                          let one = try? JSONSerialization.data(withJSONObject: obj),
                          let e = try? dec.decode(TrashEntry.self, from: one) else { continue }
                    recovered.append(e)
                }
            }
            entries = recovered.sorted { $0.date > $1.date }
            indexState = recovered.isEmpty ? .broken : .repaired
        }
        migrateLabelsOnce()
    }

    /// 老版本只存 UUID：迁移只做一次，纯内存填名字，不再逐条读 plist。
    /// bundle id 的反查挪到后台，最多 120 条，读完再回主线程合并。
    private func migrateLabelsOnce() {
        guard !fm.fileExists(atPath: labelMarkPath) else { return }
        var pending: [String] = []
        for i in entries.indices where entries[i].label.isEmpty {
            entries[i].label = entries[i].name.isEmpty ? "未命名项" : entries[i].name
            if entries[i].kind == ItemKind.orphan.rawValue { pending.append(entries[i].trashed) }
        }
        persist(force: true)
        try? Data().write(to: URL(fileURLWithPath: labelMarkPath))
        guard !pending.isEmpty else { return }

        let todo = Array(pending.prefix(120))
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var found: [String: String] = [:]
            for p in todo {
                let meta = p + "/.com.apple.mobile_container_manager.metadata.plist"
                guard let d = try? Data(contentsOf: URL(fileURLWithPath: meta), options: .mappedIfSafe),
                      let pl = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil) as? [String: Any],
                      let bid = pl["MCMMetadataIdentifier"] as? String, !bid.isEmpty else { continue }
                found[p] = bid
            }
            guard !found.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self, !self.entries.isEmpty else { return }
                var changed = false
                for i in self.entries.indices {
                    if let bid = found[self.entries[i].trashed] {
                        self.entries[i].label = bid
                        changed = true
                    }
                }
                if changed {
                    self.persist(force: true)
                    NotificationCenter.default.post(name: .jiboTrashUpdated, object: nil)
                }
            }
        }
    }

    private func persist(force: Bool = false) {
        // 防误清：解码失败时 entries 是空的，这时写盘会把磁盘索引真清掉
        if !force, entries.isEmpty,
           let d = try? Data(contentsOf: indexURL), d.count > 3 { return }
        try? fm.createDirectory(atPath: base, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        if let d = try? enc.encode(entries) { try? d.write(to: indexURL, options: .atomic) }
    }

    /// 目录真实占用（索引重建时用，限制条目数避免卡死）
    static func dirSize(_ path: String, limit: Int = 60000) -> Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(atPath: path) else { return 0 }
        var total: Int64 = 0
        var n = 0
        for case let rel as String in en {
            n += 1
            if n > limit { break }
            let full = path + "/" + rel
            if let a = try? fm.attributesOfItem(atPath: full),
               (a[.type] as? FileAttributeType) == .typeRegular {
                total += (a[.size] as? NSNumber)?.int64Value ?? 0
            }
        }
        return total
    }

    /// 索引彻底坏了：拿回收站目录里的真实文件重建条目。
    /// 原位置信息已丢失，恢复时统一落到文稿区。
    func rebuildFromDisk() -> Int {
        var out: [TrashEntry] = []
        let batches = (try? fm.contentsOfDirectory(atPath: base)) ?? []
        for batch in batches.sorted() where !batch.hasPrefix(".") {
            let dir = base + "/" + batch
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { continue }
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !name.hasPrefix(".") {
                let p = dir + "/" + name
                var isDir: ObjCBool = false
                _ = fm.fileExists(atPath: p, isDirectory: &isDir)
                let attrs = try? fm.attributesOfItem(atPath: p)
                let size: Int64 = isDir.boolValue
                    ? TrashStore.dirSize(p)
                    : ((attrs?[.size] as? NSNumber)?.int64Value ?? 0)
                let mtime = (attrs?[.modificationDate] as? Date) ?? Date()
                var kind = "回收站条目"
                var label = name
                if isDir.boolValue {
                    let meta = p + "/.com.apple.mobile_container_manager.metadata.plist"
                    if let d = try? Data(contentsOf: URL(fileURLWithPath: meta), options: .mappedIfSafe),
                       let pl = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil) as? [String: Any],
                       let bid = pl["MCMMetadataIdentifier"] as? String, !bid.isEmpty {
                        kind = ItemKind.orphan.rawValue
                        label = bid
                    }
                }
                out.append(TrashEntry(name: name,
                                      label: label,
                                      original: "",
                                      trashed: p,
                                      size: size,
                                      date: mtime,
                                      kind: kind))
            }
        }
        entries = out.sorted { $0.date > $1.date }
        indexState = entries.isEmpty ? .missing : .repaired
        persist(force: true)
        try? Data().write(to: URL(fileURLWithPath: labelMarkPath))
        return entries.count
    }

    var totalBytes: Int64 { entries.reduce(0) { $0 + $1.size } }

    /// 移入回收站：同卷 move 是秒完成的（只改目录项），不影响性能和权限
    func move(_ items: [ScanItem]) -> (moved: [TrashEntry], failed: [String], bytes: Int64) {
        var moved: [TrashEntry] = []
        var failed: [String] = []
        var bytes: Int64 = 0
        let batch = String(Int(Date().timeIntervalSince1970))
        let dir = base + "/" + batch
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)

        for it in items {
            let name = it.url.lastPathComponent
            let tag = String(UUID().uuidString.prefix(8))
            let dest = dir + "/" + tag + (name.isEmpty ? "" : "-" + name)
            do {
                try fm.moveItem(atPath: it.path, toPath: dest)
            } catch {
                // 跨卷极少见：退化成拷贝后删原文件
                do {
                    try fm.copyItem(atPath: it.path, toPath: dest)
                    try fm.removeItem(atPath: it.path)
                } catch {
                    failed.append(name)
                    continue
                }
            }
            moved.append(TrashEntry(name: name.isEmpty ? it.displayName : name,
                                    label: it.displayName,
                                    original: it.path,
                                    trashed: dest,
                                    size: it.size,
                                    date: Date(),
                                    kind: it.kind.rawValue))
            bytes += it.size
        }
        entries.append(contentsOf: moved)
        persist(force: true)
        // 只要动过 apt 区域，立刻把目录骨架补回来
        if moved.contains(where: { $0.kind == ItemKind.apt.rawValue }) {
            ScanEngine.ensureAptSkeleton()
        }
        return (moved, failed, bytes)
    }

    /// 把 NSError 翻成一句人话，UI 直接显示，别再吞掉
    static func reason(_ error: Error) -> String {
        let e = error as NSError
        let head: String
        switch (e.domain, e.code) {
        case (NSCocoaErrorDomain, NSFileNoSuchFileError): head = "文件已不存在"
        case (NSCocoaErrorDomain, NSFileWriteNoPermissionError): head = "没有写入权限"
        case (NSCocoaErrorDomain, NSFileWriteFileExistsError): head = "目标位置已被占用"
        case (NSCocoaErrorDomain, NSFileReadNoPermissionError): head = "没有读取权限"
        default: head = e.localizedDescription
        }
        return "\(head)（\(e.domain) \(e.code)）"
    }

    /// 恢复：失败必须带原因回传。原位置不可写时退到文稿区，绝不让用户点了没反应。
    func restoreDetailed(_ entry: TrashEntry) -> (ok: Bool, message: String) {
        guard fm.fileExists(atPath: entry.trashed) else {
            return (false, "回收站里已经没有这个文件了，点右侧「移除记录」清掉它")
        }
        // 索引重建出来的条目不知道原位置，直接放文稿区
        if entry.original.isEmpty {
            let fallback = "/private/var/mobile/Documents/JiboCleaner-恢复"
            try? fm.createDirectory(atPath: fallback, withIntermediateDirectories: true)
            let dest = fallback + "/" + ((entry.trashed as NSString).lastPathComponent)
            if fm.fileExists(atPath: dest) { return (false, "文稿区已有同名项：\(dest)") }
            do {
                try fm.moveItem(atPath: entry.trashed, toPath: dest)
                removeEntry(entry)
                return (true, "原位置未知，已恢复到 \(dest)")
            } catch {
                return (false, "恢复失败：\(Self.reason(error))")
            }
        }
        let parent = (entry.original as NSString).deletingLastPathComponent
        try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)

        // 原位置已存在同名项：微信这类 App 会把被搬走的库重建一份小的，
        // 以前直接拒绝覆盖，用户就永远恢复不了老数据。
        // 对「普通文件」改为先备份再覆盖；目录仍然拒绝，避免整个容器被顶掉。
        if fm.fileExists(atPath: entry.original) {
            var isDir: ObjCBool = false
            _ = fm.fileExists(atPath: entry.original, isDirectory: &isDir)
            if isDir.boolValue {
                return (false, "原位置是同名目录，为安全起见不覆盖（\(entry.original)）")
            }
            let bak = entry.original + ".jibo-bak-" + String(Int(Date().timeIntervalSince1970))
            do {
                try fm.moveItem(atPath: entry.original, toPath: bak)
            } catch {
                return (false, "原位置已有同名文件且备份失败，请先退出占用的 App：\(Self.reason(error))")
            }
            do {
                try fm.moveItem(atPath: entry.trashed, toPath: entry.original)
                removeEntry(entry)
                let bakName = (bak as NSString).lastPathComponent
                return (true, "已覆盖恢复，新文件备份为 \(bakName)")
            } catch {
                try? fm.moveItem(atPath: bak, toPath: entry.original)
                return (false, "覆盖失败，已回滚：\(Self.reason(error))")
            }
        }
        do {
            try fm.moveItem(atPath: entry.trashed, toPath: entry.original)
            removeEntry(entry)
            return (true, "已恢复到 \(entry.original)")
        } catch {
            let first = Self.reason(error)
            // 原位置（如 Containers/Data/Application）证书或容器服务拒绝写入时，退到可写的文稿区
            let fallback = "/private/var/mobile/Documents/JiboCleaner-恢复"
            try? fm.createDirectory(atPath: fallback, withIntermediateDirectories: true)
            let dest = fallback + "/" + ((entry.original as NSString).lastPathComponent)
            if !fm.fileExists(atPath: dest) {
                do {
                    try fm.moveItem(atPath: entry.trashed, toPath: dest)
                    removeEntry(entry)
                    return (true, "原位置写不进去（\(first)），已放到 \(dest)")
                } catch {
                    return (false, "恢复失败：\(first)；备用位置也失败：\(Self.reason(error))")
                }
            }
            return (false, "恢复失败：\(first)")
        }
    }

    private func removeEntry(_ entry: TrashEntry) {
        entries.removeAll { $0.trashed == entry.trashed }
        persist(force: true)
    }

    /// 全部恢复：逐条走 restoreDetailed 的同一套逻辑（含原位置不可写时的降级），
    /// 成功一条就从索引里去掉一条，失败的把原因带回去。
    func restoreAllDetailed(onProgress: ((Int, Int) -> Void)? = nil) -> (ok: Int, failed: [(String, String)]) {
        let snapshot = entries
        var ok = 0
        var failed: [(String, String)] = []
        for (i, e) in snapshot.enumerated() {
            onProgress?(i, snapshot.count)
            let r = restoreDetailed(e)
            if r.ok {
                ok += 1
            } else {
                failed.append((e.name, r.message))
            }
        }
        onProgress?(snapshot.count, snapshot.count)
        return (ok, failed)
    }

    /// 只从列表里去掉这条记录（文件已经在别处被清掉时用）
    func dropEntry(_ entry: TrashEntry) {
        removeEntry(entry)
    }

    /// 清空：逐条删，删成功才从索引移除。失败项留下并把原因带回去。
    func emptyDetailed(onProgress: ((Int, Int) -> Void)? = nil) -> (freed: Int64, ok: Int, failed: [(String, String)]) {
        var freed: Int64 = 0
        var okCount = 0
        var failed: [(String, String)] = []
        let total = entries.count
        for (i, e) in entries.enumerated() {
            onProgress?(i, total)
            if !fm.fileExists(atPath: e.trashed) {
                // 文件本来就不在了：直接清记录，不占空间也不算失败
                removedSilently.append(e)
                continue
            }
            do {
                try fm.removeItem(atPath: e.trashed)
                freed += e.size
                okCount += 1
                removedSilently.append(e)
            } catch {
                failed.append((e.name, Self.reason(error)))
            }
        }
        let dropped = Set(removedSilently.map { $0.trashed })
        entries.removeAll { dropped.contains($0.trashed) }
        removedSilently = []
        persist(force: true)
        // 索引里没有条目了，顺手把空目录删掉（失败无所谓）
        if entries.isEmpty { try? fm.removeItem(atPath: base) }
        return (freed, okCount, failed)
    }
    private var removedSilently: [TrashEntry] = []

    /// 超过 7 天自动清掉，避免回收站自己变成新的垃圾
    func purgeOld(days: Int = 7) {
        let cut = Date().addingTimeInterval(-Double(days) * 86400)
        let old = entries.filter { $0.date < cut }
        guard !old.isEmpty else { return }
        var keep: [TrashEntry] = []
        for e in old {
            if !fm.fileExists(atPath: e.trashed) { continue }        // 文件已没了，只清记录
            do { try fm.removeItem(atPath: e.trashed) }
            catch { keep.append(e) }                                  // 删不掉就留着，下次再试
        }
        let keptKeys = Set(keep.map { $0.trashed })
        entries.removeAll { $0.date < cut && !keptKeys.contains($0.trashed) }
        persist(force: true)
    }
}

struct ScanResult {
    var groups: [ItemGroup] = []
    var items: [ScanItem] = []
    var byKind: [ItemKind: [ScanItem]] = [:]
    var totalSize: Int64 = 0
    /// 本次扫描是否完整走完（false = 被停止或后台超时中断，结果不完整）
    var complete: Bool = true
    /// 结果页展示用：档位名 / 耗时秒 / 遍历目录数
    var modeTitle: String = ""
    var elapsed: Double = 0
    var dirs: Int = 0
    /// 插件注入目录检查了几处（0 = 这台机器上没找到插件目录）
    var tweakDirs: Int = 0
    /// 增量扫描跳过了多少棵未变子树
    var skippedDirs: Int = 0
    /// 因「微信锁死」被挡下的条目数（只计数，不进结果）
    var lockedCount: Int = 0
    func items(for kind: ItemKind) -> [ScanItem] { byKind[kind] ?? [] }

    /// 按归属 App 聚合（App 分组视图用）
    func appBuckets(minCount: Int = 1) -> [AppBucket] {
        var map: [String: [ScanItem]] = [:]
        for it in items {
            map[it.owner, default: []].append(it)
        }
        var named: [AppBucket] = []
        var shared: [ScanItem] = []
        for (owner, list) in map {
            if owner.isEmpty { shared = list; continue }
            let b = AppBucket(owner: owner, items: list)
            if b.items.count >= minCount { named.append(b) }
        }
        // 共享组再按类型拆，否则一个「共享 / 未归属」能吃掉几百项，看不出清的是哪类
        var out = named
        for kind in ItemKind.allCases {
            let list = shared.filter { $0.kind == kind }
            if list.count >= minCount {
                out.append(AppBucket(owner: "", items: list, kindLabel: kind.rawValue))
            }
        }
        return out.sorted { $0.totalSize > $1.totalSize }
    }
    func size(for kind: ItemKind) -> Int64 { items(for: kind).reduce(0) { $0 + $1.size } }

    /// 统一归组：扫描引擎与缓存回填都走这里，保证两条路径结果一模一样
    static func make(items raw: [ScanItem],
                     complete: Bool = true,
                     modeTitle: String = "",
                     elapsed: Double = 0,
                     dirs: Int = 0,
                     tweakDirs: Int = 0,
                     skippedDirs: Int = 0) -> ScanResult {
        var r = ScanResult()
        // 微信永久锁死：在这里统一剔除，新扫描、缓存回填、都走同一条路
        var locked = 0
        let cleaned = raw.filter { it in
            if ScanEngine.isWeChat(it) { locked += 1; return false }
            return true
        }
        let items = cleaned.sorted { $0.size > $1.size }
        r.items = items
        r.byKind = Dictionary(grouping: items, by: { $0.kind })
        r.totalSize = items.reduce(Int64(0)) { $0 + $1.size }
        r.complete = complete
        r.modeTitle = modeTitle
        r.elapsed = elapsed
        r.dirs = dirs
        r.tweakDirs = tweakDirs
        r.skippedDirs = skippedDirs
        r.lockedCount = locked
        var groups: [ItemGroup] = []
        for kind in [ItemKind.ipa, .deb] {
            let list = r.byKind[kind] ?? []
            let keyed = Dictionary(grouping: list, by: { $0.groupKey.isEmpty ? $0.path : $0.groupKey })
            for (key, g) in keyed where g.count > 1 {
                groups.append(ItemGroup(kind: kind,
                                        key: key,
                                        title: g.first?.displayName ?? key,
                                        items: g.sorted { $0.mtime > $1.mtime }))
            }
        }
        r.groups = groups.sorted { $0.totalSize > $1.totalSize }
        return r
    }
}

// MARK: - 结果缓存（下次进来直接看上次结果，不用重扫）
struct CachedItem: Codable {
    var owner: String?
    var path: String
    var size: Int64
    var kind: String
    var mtime: Date
    var groupKey: String
    var displayName: String
    var subtitle: String
    var versionString: String
}

struct CachedScan: Codable {
    var date: Date
    var tweakDirs: Int = 0
    var modeTitle: String
    var elapsed: Double
    var dirs: Int
    var complete: Bool
    var items: [CachedItem]
}

enum ScanCache {
    static let base = "/private/var/mobile/Library/JiboCleaner"
    static var fileURL: URL { URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("last-scan.json") }

    static func save(_ r: ScanResult) {
        let cached = CachedScan(date: Date(),
                                tweakDirs: r.tweakDirs,
                                modeTitle: r.modeTitle,
                                elapsed: r.elapsed,
                                dirs: r.dirs,
                                complete: r.complete,
                                items: r.items.map {
                                    CachedItem(owner: $0.owner,
                                               path: $0.path, size: $0.size, kind: $0.kind.rawValue,
                                               mtime: $0.mtime, groupKey: $0.groupKey,
                                               displayName: $0.displayName,
                                               subtitle: $0.subtitle,
                                               versionString: $0.versionString)
                                })
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        guard let d = try? enc.encode(cached) else { return }
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        try? d.write(to: fileURL, options: .atomic)
    }

    static func load(maxAge: TimeInterval = 24 * 3600) -> ScanResult? {
        guard let d = try? Data(contentsOf: fileURL) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let c = try? dec.decode(CachedScan.self, from: d) else { return nil }
        guard Date().timeIntervalSince(c.date) < maxAge else { return nil }
        let items = c.items.compactMap { ci -> ScanItem? in
            guard let k = ItemKind(rawValue: ci.kind) else { return nil }
            var it = ScanItem(path: ci.path, size: ci.size, kind: k, mtime: ci.mtime,
                              groupKey: ci.groupKey, displayName: ci.displayName,
                              subtitle: ci.subtitle, versionString: ci.versionString)
            it.owner = ci.owner ?? ""
            return it
        }
        return ScanResult.make(items: items, complete: c.complete,
                               modeTitle: c.modeTitle, elapsed: c.elapsed, dirs: c.dirs,
                               tweakDirs: c.tweakDirs)
    }

    /// 缓存时间戳（结果页横幅用）
    static func cachedDate() -> Date? {
        guard let d = try? Data(contentsOf: fileURL) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode(CachedScan.self, from: d))?.date
    }

    static func clear() { try? FileManager.default.removeItem(at: fileURL) }
}

struct ScanProgress {
    var phase: String = ""
    var scanned: Int = 0
    var currentPath: String = ""
    var foundBytes: Int64 = 0
    var visitedDirs: Int = 0
    var queued: Int = 0
    var isPaused: Bool = false
    /// 各分类实时数量，扫描页胶囊用
    var counts: [ItemKind: Int] = [:]
    /// 引擎给出的整体进度（0…1，已含阶段权重）
    var fraction: Double = 0

    /// 已遍历 / (已遍历 + 待扫)：进度环估算值
    var rawFraction: Double {
        let total = Double(visitedDirs + queued)
        guard total > 0 else { return 0 }
        return min(1, Double(visitedDirs) / total)
    }
}


// MARK: - 重复文件哈希缓存（只对全量 SHA256 缓存，二次扫描省掉重复读盘）
enum HashCache {
    private struct Entry: Codable { var h: String; var t: Double }
    private struct Store: Codable { var version: Int; var entries: [String: Entry] }

    private static let base = "/private/var/mobile/Library/JiboCleaner"
    private static var fileURL: URL { URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("hash-cache.json") }
    private static let ttl: Double = 30 * 86400

    private static var table: [String: String]? = nil
    private static var dirty = false
    private static var touched: [String: Double] = [:]

    static func key(path: String, size: Int64, mtime: Date) -> String {
        "\(path)|\(size)|\(Int(mtime.timeIntervalSince1970))"
    }

    private static func load() -> [String: String] {
        if let t = table { return t }
        var out: [String: String] = [:]
        if let d = try? Data(contentsOf: fileURL),
           let st = try? JSONDecoder().decode(Store.self, from: d) {
            let now = Date().timeIntervalSince1970
            for (k, v) in st.entries where now - v.t < ttl { out[k] = v.h }
        }
        table = out
        return out
    }

    static func get(_ key: String) -> String? { load()[key] }

    static func put(_ key: String, _ hash: String) {
        _ = load()
        table?[key] = hash
        touched[key] = Date().timeIntervalSince1970
        dirty = true
    }

    static func flush() {
        guard dirty, let t = table else { return }
        let now = Date().timeIntervalSince1970
        var entries: [String: Entry] = [:]
        for (k, h) in t {
            entries[k] = Entry(h: h, t: touched[k] ?? now)
        }
        let st = Store(version: 1, entries: entries)
        guard let d = try? JSONEncoder().encode(st) else { return }
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        try? d.write(to: fileURL, options: .atomic)
        dirty = false
    }

    static var count: Int { load().count }
    static func clear() { table = [:]; dirty = true; flush() }
}

// MARK: - 清理历史（每次清理留一条，用于趋势图）

struct CleanRecord: Codable, Identifiable {
    var id: String { ts }
    var ts: String
    var date: Date
    var bytes: Int64
    var count: Int
    /// 分类名 → 该次释放的字节
    var kinds: [String: Int64]

    var kindItems: [(ItemKind, Int64)] {
        kinds.compactMap { k, v in ItemKind(rawValue: k).map { ($0, v) } }
            .sorted { $0.1 > $1.1 }
    }
}

final class CleanHistory {
    static let shared = CleanHistory()
    private let fm = FileManager.default
    private let base = "/private/var/mobile/Library/JiboCleaner"
    private var url: URL { URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("history.json") }
    private(set) var records: [CleanRecord] = []

    init() { reload() }

    func reload() {
        guard let d = try? Data(contentsOf: url) else { records = []; return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        records = ((try? dec.decode([CleanRecord].self, from: d)) ?? []).sorted { $0.date > $1.date }
    }

    func add(items: [ScanItem], bytes: Int64) {
        guard !items.isEmpty || bytes > 0 else { return }
        var byKind: [String: Int64] = [:]
        for it in items { byKind[it.kind.rawValue, default: 0] += it.size }
        let ts = String(Int(Date().timeIntervalSince1970))
        records.insert(CleanRecord(ts: ts, date: Date(), bytes: bytes, count: items.count, kinds: byKind), at: 0)
        if records.count > 200 { records = Array(records.prefix(200)) }
        persist()
    }

    private func persist() {
        try? fm.createDirectory(atPath: base, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        if let d = try? enc.encode(records) { try? d.write(to: url, options: .atomic) }
    }

    var totalFreed: Int64 { records.reduce(0) { $0 + $1.bytes } }
    var thisWeekFreed: Int64 {
        let cut = Date().addingTimeInterval(-7 * 86400)
        return records.filter { $0.date >= cut }.reduce(0) { $0 + $1.bytes }
    }

    /// 近 7 天每天释放量（从早到晚），没有记录的天补 0
    func lastSevenDays() -> [(Date, Int64)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<7).reversed().map { back in
            let day = cal.date(byAdding: .day, value: -back, to: today) ?? today
            let sum = records.filter { cal.isDate($0.date, inSameDayAs: day) }.reduce(Int64(0)) { $0 + $1.bytes }
            return (day, sum)
        }
    }
}

// MARK: - 白名单（永不扫描、永不删除）

final class WhitelistStore {
    static let shared = WhitelistStore()
    private let fm = FileManager.default
    private let base = "/private/var/mobile/Library/JiboCleaner"
    private var url: URL { URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("whitelist.json") }
    private(set) var paths: [String] = []

    init() { reload() }

    func reload() {
        guard let d = try? Data(contentsOf: url) else { paths = []; return }
        paths = (try? JSONDecoder().decode([String].self, from: d)) ?? []
    }

    private func persist() {
        try? fm.createDirectory(atPath: base, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(paths) { try? d.write(to: url, options: .atomic) }
    }

    /// 目录前缀命中即算命中（保护整棵子树）
    func contains(_ path: String) -> Bool {
        guard !paths.isEmpty else { return false }
        let p = ScanEngine.canonical(path).lowercased()
        for w in paths {
            let k = ScanEngine.canonical(w).lowercased()
            if k.isEmpty { continue }
            if p == k || p.hasPrefix(k.hasSuffix("/") ? k : k + "/") { return true }
        }
        return false
    }

    func add(_ path: String) {
        let k = ScanEngine.canonical(path.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !k.isEmpty, k.hasPrefix("/"), !paths.contains(k) else { return }
        paths.append(k)
        paths.sort()
        persist()
    }

    func remove(_ path: String) {
        paths.removeAll { $0 == path }
        persist()
    }
}

// MARK: - 更新内容（每次版本变化首次启动弹一次）

struct ReleaseNote: Identifiable {
    var id: String { version }
    let version: String
    let title: String
    let items: [String]
}

enum Changelog {
    /// 顺序必须从新到旧，弹窗按这个顺序取到上次读过的版本为止
    static let all: [ReleaseNote] = [
        ReleaseNote(version: "1.6.0", title: "原位置有同名文件也能恢复", items: [
            "微信这类 App 会把被搬走的库重建一份小的，旧逻辑遇到同名直接拒绝",
            "现在改为先把现有的改名备份，再把回收站里的老文件放回去",
            "目录型条目仍然不覆盖，避免整个容器被顶掉"
        ]),
        ReleaseNote(version: "1.5.9", title: "条目多就崩？换懒加载", items: [
            "回收站列表改 LazyVStack，只渲染屏幕内的行",
            "索引读取整个挪到后台串行队列，主线程不再碰磁盘",
            "每行只留一个按钮，彻底删除/移除记录收进长按菜单"
        ]),
        ReleaseNote(version: "1.5.8", title: "回收站点不开的真凶", items: [
            "回收站从弹窗改成页面推入：点了必定有反应，不再受弹窗机制影响",
            "其余弹窗收敛成单一路由，不再互相覆盖",
            "顶部「全部恢复」一把搬回，带进度"
        ]),
        ReleaseNote(version: "1.5.7", title: "别搬系统缓存根", items: [
            "Library/Caches、Library/Logs 不再整目录搬进回收站，改为展开后逐项判定",
            "里面的 com.apple.* 一律不动，避免系统缓存骨架被抽走"
        ]),
        ReleaseNote(version: "1.5.6", title: "微信锁死", items: [
            "微信（com.tencent.xin）连容器、缓存、AppGroup 一起锁死：不扫、不显示、不可删",
            "锁定是内置硬规则，不走白名单文件，删不掉也改不了",
            "结果页会写「微信锁定 N 项」，让你知道挡下了多少"
        ]),
        ReleaseNote(version: "1.5.5", title: "修回收站打不开", items: [
            "回收站刷新不再在主线程逐条读容器元数据，条目多也不会卡死",
            "索引里一条旧记录坏掉不再导致整表清零（改为逐条抢救）",
            "解码失败时不再把磁盘索引覆盖成空，避免记录真丢",
            "索引实在读不出来时，可「从目录重建回收站」，文件仍能恢复到文稿区"
        ]),
        ReleaseNote(version: "1.5.4", title: "分组更细、切换更跟手", items: [
            "结果页默认回到「按类型」",
            "类型 / 按 App 切换改成整块矩形接管点击，点到就切，带轻微触感",
            "「共享 / 未归属」按类型拆开：ipa、deb、缓存各自一行",
            "按 App 视图每行多显示「已选 X MB」，勾了多少一眼看到"
        ]),
        ReleaseNote(version: "1.5.3", title: "按 App 看占用", items: [
            "结果页可切「按 App」：把同一 App 的缓存、残留、容器合到一行，按占用排序",
            "容器 UUID 自动反查 bundle id，不再是一堆乱码",
            "点进去能看这个 App 的所有清理项，支持全选、长按跳 Filza"
        ]),
        ReleaseNote(version: "1.5.2", title: "首页不再挤", items: [
            "首页改成可滚动布局，吉祥物回到内容末尾，不再被裁掉半只",
            "圆环、间距、字号整体收一档，一屏能看全主要按钮"
        ]),
        ReleaseNote(version: "1.5.1", title: "小猫上岗", items: [
            "首页圆环与「清道夫」标题不再重叠",
            "扫描时小猫贴着进度环走：扫到哪它走到哪，暂停就停住眨眼",
            "环内清扫粒子：碎屑被一圈圈吸向圆心"
        ]),
        ReleaseNote(version: "1.5.0", title: "更安全、更快", items: [
            "危险项预检：勾到会影响系统工具的条目，底部条会变红并说明后果",
            "回收站显示真实名字：UUID 换成 bundle id / 包名，旧记录自动补全",
            "分类占比条：每类左侧细条显示占本次总量的比例",
            "增量扫描：上次零命中的整棵子树，mtime 未变就整块跳过",
            "本弹窗：每次更新后首次打开告诉你改了什么"
        ]),
        ReleaseNote(version: "1.4.5", title: "换名字换脸", items: [
            "App 名改为「清道夫」，去掉季伯前缀",
            "新图标：青绿发光漩涡 + 白色扫帚剪影"
        ]),
        ReleaseNote(version: "1.4.4", title: "长按跳 Filza", items: [
            "任意条目长按可直接在 Filza 打开，失败时复制路径"
        ]),
        ReleaseNote(version: "1.4.3", title: "修 apt 事故", items: [
            "dpkg 缓存改为只删文件，lists / archives / partial 目录永久保留",
            "每次扫描前后自动补建 apt 目录骨架",
            "孤儿容器默认不再勾选；已装 App 采集补上 bundle 容器与 LaunchServices"
        ])
    ]

    private static let key = "JiboCleanerSeenVersion"

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? all.first?.version ?? "0"
    }

    static var seenVersion: String {
        get { UserDefaults.standard.string(forKey: key) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// 从上一次读到的版本之后的所有更新；首次安装只显示当前版本这一条
    static func pending() -> [ReleaseNote] {
        let seen = seenVersion
        guard !seen.isEmpty else {
            return all.first.map { [$0] } ?? []
        }
        if seen == currentVersion { return [] }
        var out: [ReleaseNote] = []
        for note in all {
            if note.version == seen { break }
            out.append(note)
        }
        return out
    }

    static func markSeen() { seenVersion = currentVersion }
}


// MARK: - 增量扫描缓存（整棵子树零命中 + mtime 未变 => 下次直接跳过）
struct CleanRootCache: Codable {
    var version: Int = 1
    var date: Date = Date()
    var roots: [String: Double] = [:]

    static let url = URL(fileURLWithPath: "/private/var/mobile/Library/JiboCleaner/cleanroots.json")
    /// 超过 7 天或一版就作废，避免旧结论长期生效
    static let ttl: TimeInterval = 7 * 24 * 3600

    static func load() -> [String: Double] {
        guard let d = try? Data(contentsOf: url) else { return [:] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let c = try? dec.decode(CleanRootCache.self, from: d),
              c.version == 1,
              Date().timeIntervalSince(c.date) < ttl else { return [:] }
        return c.roots
    }

    static func save(_ roots: [String: Double]) {
        let c = CleanRootCache(version: 1, date: Date(), roots: roots)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        guard let d = try? enc.encode(c) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? d.write(to: url, options: .atomic)
    }

    /// 由本次遍历结果算出「整棵子树零命中」的顶层目录
    /// - visited: 本次真正展开过的目录 -> mtime
    /// - found: 本次记录到的条目路径
    /// - carried: 本次被跳过、需要原样延续的旧条目
    static func build(visited: [String: Double],
                      found: [String],
                      carried: [String: Double]) -> [String: Double] {
        var hitAncestors = Set<String>()
        for fp in found {
            var p = fp
            while true {
                guard let slash = p.lastIndex(of: "/"), slash > p.startIndex else { break }
                p = String(p[p.startIndex..<slash])
                if p.isEmpty { break }
                if !hitAncestors.insert(p).inserted { break }
                if hitAncestors.count > 60000 { break }
            }
        }
        var out: [String: Double] = [:]
        // 按路径长度升序，父目录先入；子目录若父已零命中就不再重复记
        let zero = visited.filter { !hitAncestors.contains($0.key) }
            .sorted { $0.key.count < $1.key.count }
        for (path, mt) in zero {
            if isUnderAny(path, out) { continue }
            out[path] = mt
        }
        for (path, mt) in carried where !isUnderAny(path, out) {
            out[path] = mt
        }
        return out
    }

    private static func isUnderAny(_ path: String, _ roots: [String: Double]) -> Bool {
        guard !roots.isEmpty else { return false }
        var p = path
        while let slash = p.lastIndex(of: "/"), slash > p.startIndex {
            p = String(p[p.startIndex..<slash])
            if roots[p] != nil { return true }
            if p == "/" { break }
        }
        return false
    }
}


// MARK: - 按 App 分组
struct AppBucket: Identifiable {
    let owner: String
    var items: [ScanItem]
    /// 共享组再按类型细分时带上类型名（如「共享 · ipa 安装包」）
    var kindLabel: String = ""
    var id: String { owner + "#" + kindLabel }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
    var title: String {
        if !owner.isEmpty { return owner }
        return kindLabel.isEmpty ? "共享 / 未归属" : "共享 · \(kindLabel)"
    }
    /// 显示名：优先取容器里读到的 App 名，没有就用 bundle id 的末段
    var subtitle: String {
        let kinds = Set(items.map { $0.kind }).sorted { $0.rawValue < $1.rawValue }
        return "\(items.count) 项 · \(kinds.prefix(3).map { $0.rawValue }.joined(separator: " / "))"
    }
}


extension Notification.Name {
    /// 回收站后台补全名字后通知界面刷新
    static let jiboTrashUpdated = Notification.Name("JiboTrashUpdated")
}
