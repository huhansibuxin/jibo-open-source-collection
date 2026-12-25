import Foundation
import Compression

// MARK: - IPA 解析
enum IPAParser {
    /// 读 ipa 里 Payload/*.app/Info.plist 的 CFBundleIdentifier + ShortVersionString
    static func parse(_ url: URL) -> (bundleId: String?, version: String?)? {
        guard let zf = ZipReader(url: url) else { return nil }
        guard let entry = zf.findInfoPlist() else { return nil }
        guard let data = zf.extract(entry) else { return nil }

        var fmt = PropertyListSerialization.PropertyListFormat.binary
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: &fmt) as? [String: Any] else { return nil }
        let bid = plist["CFBundleIdentifier"] as? String
        let ver = (plist["CFBundleShortVersionString"] as? String)
            ?? (plist["CFBundleVersion"] as? String)
        return (bid, ver)
    }
}

// MARK: - 极简 ZIP 读取器
struct ZipReader {
    struct Entry {
        let name: String
        let compression: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private let data: Data
    private var entries: [Entry] = []

    init?(url: URL) {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        data = d
        guard let eocd = ZipReader.findEOCD(in: d) else { return nil }
        let entryCount = Int(d.uint16(eocd + 10))
        let cdOffset  = Int(d.uint32(eocd + 16))
        var p = cdOffset
        for _ in 0..<entryCount {
            guard p + 46 <= d.count else { break }
            guard d.uint32(p) == 0x02014b50 else { break }
            let comp  = d.uint16(p + 10)
            let csize = Int(d.uint32(p + 20))
            let usize = Int(d.uint32(p + 24))
            let nlen  = Int(d.uint16(p + 28))
            let elen  = Int(d.uint16(p + 30))
            let clen  = Int(d.uint16(p + 32))
            let lho   = Int(d.uint32(p + 42))
            guard p + 46 + nlen <= d.count else { break }
            let nameData = d.subdata(in: (p + 46)..<(p + 46 + nlen))
            let name = String(decoding: nameData, as: UTF8.self)
            entries.append(Entry(name: name, compression: comp,
                                 compressedSize: csize, uncompressedSize: usize,
                                 localHeaderOffset: lho))
            p += 46 + nlen + elen + clen
        }
        if entries.isEmpty { return nil }
    }

    static func findEOCD(in d: Data) -> Int? {
        let sig: UInt32 = 0x06054b50
        guard d.count >= 22 else { return nil }
        let maxBack = min(d.count, 66000)
        var i = d.count - 22
        let lower = d.count - maxBack
        while i >= lower {
            if d.uint32(i) == sig { return i }
            i -= 1
        }
        return nil
    }

    /// 找 Payload/Xxx.app/Info.plist（优先最短路径）
    func findInfoPlist() -> Entry? {
        let candidates = entries.filter {
            $0.name.hasPrefix("Payload/") && $0.name.hasSuffix("/Info.plist")
                && !$0.name.hasSuffix("_MASReceipt/Info.plist")
        }
        return candidates.min { $0.name.count < $1.name.count }
            ?? entries.first { $0.name.hasSuffix("Info.plist") }
    }

    func extract(_ e: Entry) -> Data? {
        let lho = e.localHeaderOffset
        guard lho + 30 <= data.count, data.uint32(lho) == 0x04034b50 else { return nil }
        let nlen = Int(data.uint16(lho + 26))
        let elen = Int(data.uint16(lho + 28))
        let start = lho + 30 + nlen + elen
        let end = start + e.compressedSize
        guard end <= data.count, start <= end else { return nil }
        let raw = data.subdata(in: start..<end)

        if e.compression == 0 { return raw }
        guard e.compression == 8 else { return nil }
        return raw.inflate(to: e.uncompressedSize)
    }
}

// MARK: - DEB 解析
enum DEBParser {
    /// ar 成员列表
    static func arMembers(_ d: Data) -> [(name: String, offset: Int, size: Int)] {
        var out: [(String, Int, Int)] = []
        guard d.count > 8,
              String(decoding: d.subdata(in: 0..<8), as: UTF8.self) == "!<arch>\n" else { return out }
        var p = 8
        while p + 60 <= d.count {
            let nameRaw = String(decoding: d.subdata(in: (p + 0)..<(p + 16)), as: UTF8.self)
            var name = nameRaw.trimmingCharacters(in: .whitespaces)
            if name.hasSuffix("/") { name.removeLast() }
            let sizeStr = String(decoding: d.subdata(in: (p + 48)..<(p + 58)), as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
            guard let size = Int(sizeStr) else { break }
            out.append((name, p + 60, size))
            p += 60 + size + (size % 2)
        }
        return out
    }

    /// 从 deb 里取 control 文本（.gz 解压；.xz 走文件名兜底）
    static func control(_ url: URL) -> (package: String?, version: String?, arch: String?)? {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        for m in arMembers(d) where m.name.hasPrefix("control.tar") {
            guard m.offset + m.size <= d.count else { continue }
            let blob = d.subdata(in: m.offset..<(m.offset + m.size))
            let raw: Data?
            if m.name.hasSuffix(".gz") {
                raw = blob.gunzip()
            } else if m.name.hasSuffix(".xz") || m.name.hasSuffix(".lzma") {
                raw = nil
            } else {
                raw = blob
            }
            if let raw, let txt = extractControlFromTar(raw) {
                return parse(txt)
            }
        }
        return nil
    }

    static func extractControlFromTar(_ d: Data) -> String? {
        var p = 0
        while p + 512 <= d.count {
            let header = d.subdata(in: p..<(p + 512))
            if header.allSatisfy({ $0 == 0 }) { return nil }
            let nameBytes = header.subdata(in: 0..<100)
            let name = String(decoding: nameBytes.prefix { $0 != 0 }, as: UTF8.self)
            let sizeBytes = header.subdata(in: 124..<136)
            let sizeStr = String(decoding: sizeBytes.prefix { $0 != 0 }, as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
            let size = Int(sizeStr, radix: 8) ?? 0

            if name == "control" || name == "./control" {
                let s = p + 512
                let e = min(s + size, d.count)
                guard s < e else { return nil }
                return String(decoding: d.subdata(in: s..<e), as: UTF8.self)
            }
            p += 512 + ((size + 511) / 512) * 512
        }
        return nil
    }

    static func parse(_ txt: String) -> (String?, String?, String?) {
        var pkg: String?, ver: String?, arch: String?
        for line in txt.split(separator: "\n", omittingEmptySubsequences: false) {
            let l = String(line).replacingOccurrences(of: "\0", with: "")
            if l.isEmpty { break }
            if let r = l.range(of: ":") {
                let k = String(l[..<r.lowerBound]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(l[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                switch k {
                case "package":      pkg = v
                case "version":      ver = v.replacingOccurrences(of: ".deb", with: "")
                case "architecture": arch = v
                default: break
                }
            }
        }
        return (pkg, ver, arch)
    }

    /// 文件名兜底：Foo_1.2.3_roothide.deb
    static func fromFilename(_ name: String) -> (String?, String?, String?) {
        var base = name
        if base.hasSuffix(".deb") { base = String(base.dropLast(4)) }
        let parts = base.components(separatedBy: "_")
        guard parts.count >= 2 else { return (base, nil, nil) }
        let pkg = parts[0]
        var ver: String? = parts[1]
        var arch: String?
        if let last = parts.last, last.contains("arm64") || last.contains("iphoneos") {
            arch = last
        }
        ver = ver?.replacingOccurrences(of: ".deb", with: "")
        return (pkg, ver, arch)
    }
}

// MARK: - Data 小工具
extension Data {
    func uint16(_ o: Int) -> UInt16 {
        guard o + 2 <= count, o >= 0 else { return 0 }
        return UInt16(self[o]) | (UInt16(self[o + 1]) << 8)
    }
    func uint32(_ o: Int) -> UInt32 {
        guard o + 4 <= count, o >= 0 else { return 0 }
        return UInt32(self[o]) | (UInt32(self[o + 1]) << 8)
            | (UInt32(self[o + 2]) << 16) | (UInt32(self[o + 3]) << 24)
    }

    func inflate(to expected: Int) -> Data? {
        guard !isEmpty else { return nil }
        let cap = Swift.max(expected, 4096)
        var out = Data(count: cap)
        let written: Int = out.withUnsafeMutableBytes { dst in
            self.withUnsafeBytes { src in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, cap, s, count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return out.prefix(written)
    }

    func gunzip() -> Data? {
        guard count > 18 else { return nil }
        let body = subdata(in: 10..<(count - 8))
        let cap = Swift.max(count * 8, 64 * 1024)
        var out = Data(count: cap)
        let written: Int = out.withUnsafeMutableBytes { dst in
            body.withUnsafeBytes { src in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, cap, s, body.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return out.prefix(written)
    }
}