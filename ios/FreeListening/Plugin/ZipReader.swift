import Foundation
import Compression

enum ZipError: LocalizedError {
    case invalidArchive
    case corrupted(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive: return "不是有效的 ZIP 压缩包"
        case .corrupted(let name): return "压缩包已损坏：\(name)"
        case .unsupported(let message): return message
        }
    }
}

/// 轻量 ZIP 读取器：支持 store（0）与 deflate（8），用于导入插件包。
enum ZipReader {
    static func read(data: Data) throws -> [String: Data] {
        let bytes = [UInt8](data)
        let count = bytes.count
        guard count >= 22 else { throw ZipError.invalidArchive }

        // 从尾部查找 EOCD（End Of Central Directory）
        let searchStart = max(0, count - 65557)
        var eocd = -1
        var i = count - 22
        while i >= searchStart {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4b && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.invalidArchive }

        let totalEntries = Int(u16(bytes, eocd + 10))
        let cdOffset = Int(u32(bytes, eocd + 16))
        guard totalEntries >= 0, cdOffset >= 0, cdOffset < count else { throw ZipError.invalidArchive }
        if totalEntries == 0xFFFF || cdOffset == 0xFFFFFFFF { throw ZipError.unsupported("暂不支持 ZIP64 格式的插件包") }

        var result: [String: Data] = [:]
        var p = cdOffset
        for _ in 0..<totalEntries {
            guard p + 46 <= count else { throw ZipError.invalidArchive }
            guard bytes[p] == 0x50, bytes[p + 1] == 0x4b, bytes[p + 2] == 0x01, bytes[p + 3] == 0x02 else { throw ZipError.invalidArchive }
            let method = Int(u16(bytes, p + 10))
            let compSize = Int(u32(bytes, p + 20))
            let uncompSize = Int(u32(bytes, p + 24))
            let nameLen = Int(u16(bytes, p + 28))
            let extraLen = Int(u16(bytes, p + 30))
            let commentLen = Int(u16(bytes, p + 32))
            let localOffset = Int(u32(bytes, p + 42))
            guard p + 46 + nameLen <= count else { throw ZipError.invalidArchive }
            let nameData = Data(bytes[(p + 46)..<(p + 46 + nameLen)])
            let name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            p += 46 + nameLen + extraLen + commentLen

            if name.isEmpty || name.hasSuffix("/") { continue }
            if name.hasPrefix("__MACOSX/") || name.contains("/__MACOSX/") { continue }
            let baseName = (name as NSString).lastPathComponent
            if baseName == ".DS_Store" || baseName.hasPrefix("._") { continue }

            guard localOffset >= 0, localOffset + 30 <= count else { throw ZipError.corrupted(name) }
            guard bytes[localOffset] == 0x50, bytes[localOffset + 1] == 0x4b else { throw ZipError.corrupted(name) }
            let lNameLen = Int(u16(bytes, localOffset + 26))
            let lExtraLen = Int(u16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + lNameLen + lExtraLen
            guard dataStart + compSize <= count else { throw ZipError.corrupted(name) }
            let comp = Data(bytes[dataStart..<(dataStart + compSize)])

            let content: Data
            if method == 0 {
                content = comp
            } else if method == 8 {
                guard let inflated = inflate(comp, expectedSize: uncompSize) else { throw ZipError.corrupted(name) }
                content = inflated
            } else {
                continue
            }
            result[name] = content
        }
        return result
    }

    private static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        if data.isEmpty { return Data() }
        let capacity = max(expectedSize, 1)
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, capacity, s, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        if written == 0 { return nil }
        return Data(out.prefix(written))
    }

    private static func u16(_ b: [UInt8], _ offset: Int) -> UInt16 {
        return UInt16(b[offset]) | (UInt16(b[offset + 1]) << 8)
    }

    private static func u32(_ b: [UInt8], _ offset: Int) -> UInt32 {
        return UInt32(b[offset])
            | (UInt32(b[offset + 1]) << 8)
            | (UInt32(b[offset + 2]) << 16)
            | (UInt32(b[offset + 3]) << 24)
    }
}