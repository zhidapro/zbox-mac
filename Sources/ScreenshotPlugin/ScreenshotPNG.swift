import CoreGraphics
import Foundation
import ToolboxUI
import zlib

enum ScreenshotPNG {
    static func data(_ image: CGImage) -> Data? {
        pngData(image).map(optimize)
    }

    /// Recompress only the PNG byte stream: pixels, filters, alpha and color metadata stay intact.
    static func optimize(_ original: Data) -> Data {
        // Detailed captures already exceed the 50 ms zlib budget at ~450 KB.
        // Bound the encoded size before copying IDAT chunks. Large, flat screenshots
        // still get the extra compression because their first PNG is small.
        guard original.count <= 384 * 1024 else { return original }
        guard original.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return original }
        var chunks: [(range: Range<Int>, isImage: Bool)] = []
        var compressed = Data(), offset = 8
        while offset + 12 <= original.count {
            let length = original[offset..<offset + 4].reduce(0) { ($0 << 8) | Int($1) }
            let end = offset + 12 + length
            guard end <= original.count else { return original }
            let isImage = original[offset + 4..<offset + 8].elementsEqual("IDAT".utf8)
            chunks.append((offset..<end, isImage))
            if isImage { compressed.append(original[offset + 8..<end - 4]) }
            offset = end
        }
        guard offset == original.count, !compressed.isEmpty, compressed.count <= UInt32.max,
              let smaller = recompress(compressed), smaller.count < compressed.count else { return original }
        var result = Data(original.prefix(8)), inserted = false
        for chunk in chunks {
            if !chunk.isImage { result.append(original[chunk.range]); continue }
            guard !inserted else { continue }
            inserted = true
            var payload = Data("IDAT".utf8); payload.append(smaller)
            var length = UInt32(smaller.count).bigEndian
            withUnsafeBytes(of: &length) { result.append(contentsOf: $0) }
            result.append(payload)
            var crc = payload.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))).bigEndian }
            withUnsafeBytes(of: &crc) { result.append(contentsOf: $0) }
        }
        return result.count < original.count ? result : original
    }

    private static func recompress(_ data: Data) -> Data? {
        var decoder = z_stream(), encoder = z_stream()
        guard inflateInit_(&decoder, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&decoder) }
        guard deflateInit_(&encoder, Z_BEST_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(&encoder) }
        // Recompression is optional. Keep its size savings on simple captures, but return
        // the original lossless PNG when detailed/Retina images would delay completion.
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(50))
        // Long screenshots can contain hundreds of MB of pixels. Never inflate the whole image at once.
        let capacity = 64 * 1024
        var decoded = [UInt8](repeating: 0, count: capacity), encoded = decoded, result = Data()
        let succeeded = data.withUnsafeBytes { source in
            decoded.withUnsafeMutableBytes { input in
                encoded.withUnsafeMutableBytes { output in
                    decoder.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                    decoder.avail_in = uInt(source.count)
                    while !Task.isCancelled, ContinuousClock.now < deadline {
                        decoder.next_out = input.bindMemory(to: Bytef.self).baseAddress
                        decoder.avail_out = uInt(capacity)
                        let status = inflate(&decoder, Z_NO_FLUSH)
                        guard status == Z_OK || status == Z_STREAM_END else { return false }
                        encoder.next_in = input.bindMemory(to: Bytef.self).baseAddress
                        encoder.avail_in = uInt(capacity) - decoder.avail_out
                        let flush = status == Z_STREAM_END ? Z_FINISH : Z_NO_FLUSH
                        var encodedStatus: Int32 = Z_OK
                        repeat {
                            guard !Task.isCancelled, ContinuousClock.now < deadline else { return false }
                            encoder.next_out = output.bindMemory(to: Bytef.self).baseAddress
                            encoder.avail_out = uInt(capacity)
                            encodedStatus = deflate(&encoder, flush)
                            guard encodedStatus == Z_OK || encodedStatus == Z_STREAM_END else { return false }
                            result.append(output.bindMemory(to: UInt8.self).baseAddress!, count: capacity - Int(encoder.avail_out))
                            if result.count >= data.count { return false }
                        } while encoder.avail_in > 0 || (flush == Z_FINISH && encodedStatus != Z_STREAM_END) || encoder.avail_out == 0
                        if status == Z_STREAM_END { return encodedStatus == Z_STREAM_END && decoder.avail_in == 0 }
                    }
                    return false
                }
            }
        }
        return succeeded ? result : nil
    }
}
