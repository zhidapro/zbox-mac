import Foundation
import CZlib

public enum NotesContentError: Error, Equatable {
    case invalidCompression, tooLarge, malformed, unsupported
}

public struct NotesRun: Equatable {
    public let length: Int
    public let paragraphStyle: Int?
    public let checked: Bool?
    public let bold: Bool
    public let italic: Bool
    public let underlined: Bool
    public let strikethrough: Bool
    public let link: String?
    public let attachmentID: String?
    public let attachmentType: String?
    public let hasUnsupportedFormatting: Bool
}

public struct NotesContent: Equatable {
    public let text: String
    public let runs: [NotesRun]
    /// Parse the supported compressed NoteStore protobuf structure, without guessing on unknown input.
    public init(compressed: Data, maximumBytes: Int = 64 * 1024 * 1024) throws {
        let raw = try gunzip(compressed, limit: maximumBytes)
        let document = try Proto(raw).message(2)
        let note = try document.message(3)
        guard let text = try note.string(2) else { throw NotesContentError.malformed }
        let runs = try note.messages(5).map { item -> NotesRun in
            guard let size = try item.integer(1), size <= UInt64(Int.max) else { throw NotesContentError.malformed }
            let paragraph = try item.optionalMessage(2)
            let style = try paragraph?.integer(1).map { Int(truncatingIfNeeded: $0) }
            let checklist = try paragraph?.optionalMessage(5)
            let checked = try checklist?.integer(2).map { $0 != 0 }
            let weight = try item.integer(5) ?? 0
            let attachment = try item.optionalMessage(12)
            return try NotesRun(length: Int(size), paragraphStyle: style, checked: checked,
                                bold: weight == 1 || weight == 3, italic: weight == 2 || weight == 3,
                                underlined: (item.integer(6) ?? 0) != 0,
                                strikethrough: (item.integer(7) ?? 0) != 0,
                                link: item.string(9), attachmentID: attachment?.string(1), attachmentType: attachment?.string(2),
                                hasUnsupportedFormatting: item.hasFieldsOutside([1, 2, 5, 6, 7, 9, 12]) ||
                                    (paragraph?.hasFieldsOutside([1, 5]) ?? false) || weight > 3)
        }
        // Attribute offsets in this format are UTF-16, including surrogate pairs.
        let textLength = text.utf16.count
        var total = 0
        for run in runs {
            guard run.length <= textLength - total else { throw NotesContentError.unsupported }
            total += run.length
        }
        guard runs.isEmpty || total == textLength else { throw NotesContentError.unsupported }
        self.text = text; self.runs = runs
    }
}

private func gunzip(_ data: Data, limit: Int) throws -> Data {
    guard data.count <= Int(UInt32.max), limit > 0 else { throw NotesContentError.tooLarge }
    var stream = z_stream()
    guard inflateInit2_(&stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw NotesContentError.invalidCompression }
    defer { inflateEnd(&stream) }
    var output = Data()
    let result: Int32 = data.withUnsafeBytes { input in
        stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
        stream.avail_in = uInt(data.count)
        var buffer = [UInt8](repeating: 0, count: 32_768)
        while true {
            let status = buffer.withUnsafeMutableBytes { chunk -> Int32 in
                stream.next_out = chunk.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(chunk.count)
                return inflate(&stream, Z_NO_FLUSH)
            }
            let count = buffer.count - Int(stream.avail_out)
            if count > limit - output.count { return Z_MEM_ERROR }
            output.append(contentsOf: buffer.prefix(count))
            if status == Z_STREAM_END { return stream.avail_in == 0 ? Z_STREAM_END : Z_DATA_ERROR }
            if status != Z_OK || (count == 0 && stream.avail_in == 0) { return Z_DATA_ERROR }
        }
    }
    if result == Z_MEM_ERROR { throw NotesContentError.tooLarge }
    guard result == Z_STREAM_END else { throw NotesContentError.invalidCompression }
    return output
}

private struct Proto {
    private struct Field { let number: UInt64; let integer: UInt64?; let bytes: Data? }
    private let fields: [Field]
    init(_ data: Data) throws {
        let bytes = [UInt8](data); var offset = 0; var fields: [Field] = []
        func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for i in 0..<10 {
                guard offset < bytes.count else { throw NotesContentError.malformed }
                let b = bytes[offset]; offset += 1
                if i == 9 && b > 1 { throw NotesContentError.malformed }
                value |= UInt64(b & 0x7f) << (7 * i)
                if b & 0x80 == 0 { return value }
            }
            throw NotesContentError.malformed
        }
        while offset < bytes.count {
            guard fields.count < 1_000_000 else { throw NotesContentError.tooLarge }
            let key = try varint(), number = key >> 3
            guard number > 0 else { throw NotesContentError.malformed }
            switch key & 7 {
            case 0: fields.append(Field(number: number, integer: try varint(), bytes: nil))
            case 1, 5:
                let length = key & 7 == 1 ? 8 : 4
                guard length <= bytes.count - offset else { throw NotesContentError.malformed }
                offset += length; fields.append(Field(number: number, integer: nil, bytes: nil))
            case 2:
                let size = try varint()
                guard size <= UInt64(bytes.count - offset) else { throw NotesContentError.malformed }
                let end = offset + Int(size)
                fields.append(Field(number: number, integer: nil, bytes: Data(bytes[offset..<end]))); offset = end
            default: throw NotesContentError.unsupported
            }
        }
        self.fields = fields
    }
    func hasFieldsOutside(_ allowed: Set<UInt64>) -> Bool { fields.contains { !allowed.contains($0.number) } }
    func integer(_ number: UInt64) throws -> UInt64? {
        guard let f = fields.last(where: { $0.number == number }) else { return nil }
        guard let v = f.integer else { throw NotesContentError.malformed }; return v
    }
    func string(_ number: UInt64) throws -> String? {
        guard let f = fields.last(where: { $0.number == number }) else { return nil }
        guard let b = f.bytes, let s = String(data: b, encoding: .utf8) else { throw NotesContentError.malformed }; return s
    }
    func optionalMessage(_ number: UInt64) throws -> Proto? {
        guard let f = fields.last(where: { $0.number == number }) else { return nil }
        guard let b = f.bytes else { throw NotesContentError.malformed }; return try Proto(b)
    }
    func message(_ number: UInt64) throws -> Proto { guard let m = try optionalMessage(number) else { throw NotesContentError.malformed }; return m }
    func messages(_ number: UInt64) throws -> [Proto] {
        try fields.filter { $0.number == number }.map { guard let b = $0.bytes else { throw NotesContentError.malformed }; return try Proto(b) }
    }
}
