import Foundation

/// Small bridge messages assemble a bounded resource without placing image data
/// in the host's 64 KiB process-control protocol.
final class BoundedTransfers {
    enum TransferError: Error { case invalid, tooLarge, missing, incomplete }
    private struct Entry { let expected: Int; var data: Data }
    private var entries: [String: Entry] = [:]
    private(set) var reserved = 0
    static let maximumItem = 20 * 1024 * 1024
    static let maximumTotal = 128 * 1024 * 1024
    static let maximumChunk = 24 * 1024
    static let maximumItems = 256

    func begin(size: Int) throws -> String {
        guard size >= 0, size <= Self.maximumItem, reserved + size <= Self.maximumTotal, entries.count < Self.maximumItems else { throw TransferError.tooLarge }
        let id = UUID().uuidString.lowercased()
        entries[id] = Entry(expected: size, data: Data()); reserved += size
        return id
    }
    func append(id: String, offset: Int, base64: String) throws {
        guard var item = entries.removeValue(forKey: id) else { throw TransferError.missing }
        defer { entries[id] = item }
        guard base64.utf8.count <= ((Self.maximumChunk + 2) / 3) * 4,
              let data = Data(base64Encoded: base64), data.count <= Self.maximumChunk,
              offset == item.data.count, item.data.count + data.count <= item.expected,
              !data.isEmpty else { throw TransferError.invalid }
        item.data.append(data)
    }
    func data(id: String) throws -> Data {
        guard let item = entries[id] else { throw TransferError.missing }
        guard item.data.count == item.expected else { throw TransferError.incomplete }
        return item.data
    }
    func insert(data: Data) throws -> String {
        let id = try begin(size: data.count)
        entries[id]?.data = data
        return id
    }
    func chunk(id: String, offset: Int) throws -> (data: String, next: Int, size: Int) {
        let value = try data(id: id)
        guard offset >= 0, offset <= value.count else { throw TransferError.invalid }
        let end = min(offset + Self.maximumChunk, value.count)
        return (value.subdata(in: offset..<end).base64EncodedString(), end, value.count)
    }
    func discard(id: String) {
        guard let value = entries.removeValue(forKey: id) else { return }
        reserved -= value.expected
    }
    func clear() { entries.removeAll(); reserved = 0 }
}
