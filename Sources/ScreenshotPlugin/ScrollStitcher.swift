import CoreGraphics
import simd

/// Matches vertical overlap in captured pixels. Uncertain or reverse frames never alter the result.
// LongCapture awaits each worker before accessing the stitcher again.
final class ScrollStitcher: @unchecked Sendable {
    enum Result: Equatable { case added(Int), unchanged, reverse, unmatched, limitReached }
    private struct Signature {
        let pixels: [UInt8]
        let gray: [UInt8]
        let detail: [UInt8] // 0 or 1 so the same mask selects and counts samples.
        let rows: [Int]
    }
    private var previous: Signature
    private var strips: [CGImage]
    private var fixedTop = 0
    private var movingColumns = 4..<124
    let width: Int
    let frameHeight: Int
    private(set) var height: Int
    private static let columns = 128

    private let pixelBudget: Int
    private var thumbnail: CGImage?
    private var thumbnailScale: CGFloat = 0
    private var thumbnailHeight = 0
    private var thumbnailStripCount = 0

    init?(_ image: CGImage, pixelBudget: Int = 64_000_000) {
        self.pixelBudget = pixelBudget
        guard image.width > 0, image.height <= pixelBudget / image.width else { return nil }
        guard image.width >= 40, image.height >= 80, let signature = Self.signature(image) else { return nil }
        width = image.width; frameHeight = image.height; height = image.height
        previous = signature; strips = [image]
    }
    private static func signature(_ image: CGImage) -> Signature? {
        guard let context = CGContext(data: nil, width: columns, height: image.height, bitsPerComponent: 8, bytesPerRow: columns * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: image.height))
        let pixels = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: columns * image.height * 4))
        var gray = [UInt8](repeating: 0, count: columns * image.height)
        for index in gray.indices {
            let offset = index * 4
            gray[index] = UInt8((30 * Int(pixels[offset]) + 59 * Int(pixels[offset + 1]) + 11 * Int(pixels[offset + 2])) / 100)
        }
        var detail = [UInt8](repeating: 0, count: columns * image.height)
        var strength = [Int](repeating: 0, count: image.height)
        for y in 0..<image.height {
            for x in 4..<(columns - 4) {
                let index = (y * columns + x) * 4
                let above = (max(0, y - 1) * columns + x) * 4
                var contrast = 0
                for channel in 0..<3 {
                    contrast = max(contrast, abs(Int(pixels[index + channel]) - Int(pixels[index + 4 + channel])),
                                   abs(Int(pixels[index + channel]) - Int(pixels[above + channel])))
                }
                detail[y * columns + x] = contrast >= 8 ? 1 : 0
                strength[y] += contrast
            }
        }
        // Sample the strongest content in each band, rather than fixed rows that can all land in whitespace.
        var rows: [Int] = []
        let bandHeight = max(1, image.height / 64)
        for start in stride(from: 0, to: image.height, by: bandHeight) {
            let end = min(image.height, start + bandHeight)
            if let row = (start..<end).max(by: { strength[$0] < strength[$1] }), strength[row] >= 32 { rows.append(row) }
        }
        return Signature(pixels: pixels, gray: gray, detail: detail, rows: rows)
    }
    private func score(_ a: Signature, _ b: Signature, offset: Int, resolvingTie: Bool = false) -> Double {
        let columns = Self.columns
        var patches: [Double] = []
        patches.reserveCapacity((a.rows.count + b.rows.count) * ((movingColumns.count + 14) / 15))
        var hasMatch = false
        func vector(_ bytes: [UInt8], _ start: Int) -> SIMD16<UInt8> {
            bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: start, as: SIMD16<UInt8>.self) }
        }
        func compare(_ ay: Int, _ by: Int) {
            guard min(ay, by) >= fixedTop, ay < frameHeight, by < frameHeight else { return }
            // Independent patches let stationary chrome or a small animation be an
            // outlier, instead of letting it reject the entire scrolling viewport.
            for left in stride(from: movingColumns.lowerBound, to: movingColumns.upperBound, by: 15) {
                let ai = ay * columns + left, bi = by * columns + left
                var difference = 0, samples = 0
                if left + 15 <= movingColumns.upperBound {
                    // The four-column margin keeps the 16th byte in this row.
                    // Mask it out to preserve the original 15-pixel patches.
                    var mask = vector(a.detail, ai) | vector(b.detail, bi)
                    mask[15] = 0
                    samples = Int(simd_reduce_add(mask))
                    guard samples >= 2 else { continue }
                    let first = vector(a.gray, ai), second = vector(b.gray, bi)
                    let delta = simd_max(first, second) &- simd_min(first, second)
                    // Widen before summing: the largest possible sum is 15 × 255.
                    difference = Int(simd_reduce_add(SIMD16<UInt16>(truncatingIfNeeded: delta &* mask)))
                } else {
                    for i in 0..<(movingColumns.upperBound - left) where a.detail[ai + i] != 0 || b.detail[bi + i] != 0 {
                        difference += abs(Int(a.gray[ai + i]) - Int(b.gray[bi + i])); samples += 1
                    }
                }
                if samples >= 2 {
                    let error = Double(difference) / Double(samples)
                    patches.append(error)
                    if error < 8 { hasMatch = true }
                }
            }
        }
        for row in a.rows { compare(row, row - offset) }
        for row in b.rows { compare(row + offset, row) }
        guard patches.count >= 3, hasMatch else { return .greatestFiniteMagnitude }
        patches.sort()
        // A repeated list must also agree outside its best 70% of patches.
        // Use a looser bound here to tolerate fixed controls and repainting,
        // without discarding all of a differing release title or paragraph.
        let consensus = max(3, Int(ceil(Double(patches.count) * 0.9)))
        guard patches.prefix(consensus).reduce(0, +) / Double(consensus) < 16 else { return .greatestFiniteMagnitude }
        // Tied offsets must also explain distinctive labels in otherwise repeated rows.
        if resolvingTie { return patches.reduce(0, +) / Double(patches.count) }
        let retained = max(3, Int(ceil(Double(patches.count) * 0.7)))
        return patches.prefix(retained).reduce(0, +) / Double(retained)
    }
    private func overlapError(_ current: Signature, offset: Int) -> Double {
        let coverage = Double(frameHeight - abs(offset)) / Double(frameHeight)
        return score(previous, current, offset: offset, resolvingTie: true) / (coverage * coverage)
    }

    private func match(_ current: Signature, reverse: Bool) -> (shift: Int, score: Double)? {
        let minimumOverlap = max(24, frameHeight / 16)
        var best = (shift: 0, score: Double.greatestFiniteMagnitude)
        var scores: [(Int, Double)] = []
        for shift in 1...(frameHeight - minimumOverlap) {
            let error = score(previous, current, offset: reverse ? -shift : shift)
            guard error < 8 else { continue }
            // Rank accepted candidates by both agreement and overlap coverage. A small
            // repeated list must be substantially cleaner to beat a large overlap.
            // Keep acceptance separate so a unique fast scroll can still be recognized.
            let coverage = Double(frameHeight - shift) / Double(frameHeight)
            let value = error / (coverage * coverage)
            scores.append((shift, value))
            if value < best.score { best = (shift, value) }
        }
        guard best.shift > 0 else { return nil }
        // Repeated bands and large blank areas can produce several equally valid offsets.
        let contenders = scores.filter { $0.1 < best.score + 0.2 }
        if contenders.contains(where: { abs($0.0 - best.shift) > 3 }) {
            let ranked = contenders.map { shift, _ in
                (shift: shift, error: overlapError(current, offset: reverse ? -shift : shift))
            }.sorted { $0.error < $1.error }
            guard let first = ranked.first else { return nil }
            guard first.error < 4,
                  !ranked.contains(where: { abs($0.shift - first.shift) > 3 && $0.error < first.error + 1 }) else { return nil }
            return contenders.first { $0.0 == first.shift }
        }
        return best
    }
    func append(_ image: CGImage, settledAfterWheel: Bool = false) -> Result {
        guard image.width == width, image.height == frameHeight, let current = Self.signature(image) else { return .unmatched }
        if previous.pixels == current.pixels { return .unchanged }
        // Require changes on two distinct rows before a column enters the matching range.
        var activeColumns: Range<Int>?
        let columns = Self.columns
        for x in 4..<(columns - 4) {
            var foundChange = false
            for index in stride(from: x, to: current.gray.count, by: columns) {
                let delta = abs(Int(previous.gray[index]) - Int(current.gray[index]))
                guard delta > 3 else { continue }
                if foundChange {
                    let left = activeColumns?.lowerBound ?? x
                    activeColumns = left..<(x + 1)
                    break
                }
                foundChange = true
            }
        }
        guard let activeColumns else { return .unchanged }
        movingColumns = activeColumns
        // Find fixed detail above the first moving row (for example a sticky browser header).
        fixedTop = 0
        for y in 0..<(frameHeight / 3) {
            var stationary = 0, moving = 0
            for x in movingColumns {
                let i = y * Self.columns + x
                guard previous.detail[i] != 0 || current.detail[i] != 0 else { continue }
                if abs(Int(previous.gray[i]) - Int(current.gray[i])) < 8 { stationary += 1 }
                else { moving += 1 }
            }
            if moving >= 2 && moving > stationary / 2 { break }
            if stationary >= 2 { fixedTop = y + 1 }
        }
        let forward = match(current, reverse: false), backward = match(current, reverse: true)
        // Pixel equality misses text repainting and local animations. Let zero
        // displacement compete with scrolling, using the same content and score.
        // Keep the last accepted frame so ignored changes cannot accumulate drift.
        let stationary = score(previous, current, offset: 0)
        if stationary < 8, stationary <= (forward?.score ?? .greatestFiniteMagnitude) + 0.2,
           stationary <= (backward?.score ?? .greatestFiniteMagnitude) + 0.2 {
            // A periodic list can look stationary until its less common labels are compared.
            let zero = score(previous, current, offset: 0, resolvingTie: true)
            let candidates = [forward?.shift, backward.map { -$0.shift }].compactMap { $0 }
            let moving = candidates.map { overlapError(current, offset: $0) }.min() ?? .greatestFiniteMagnitude
            if moving >= 4 || zero <= moving + 1 { return .unchanged }
        }
        if let backward, forward == nil || backward.score + 0.2 < forward!.score
            || (abs(backward.score - forward!.score) <= 0.2 && backward.shift < forward!.shift) { return .reverse }
        guard let shift = forward?.shift else { return .unmatched }
        guard shift <= pixelBudget / width - height else { return .limitReached }
        guard let crop = image.cropping(to: CGRect(x: 0, y: frameHeight - shift, width: width, height: shift)),
              let context = CGContext(data: nil, width: width, height: shift, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .unmatched }
        // Materialize the strip, so a small crop does not retain an entire captured display.
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: shift))
        guard let strip = context.makeImage() else { return .unmatched }
        if settledAfterWheel { refreshRevealedContent(image, signature: current, shift: shift) }
        strips.append(strip); previous = current; height += shift
        return .added(shift)
    }
    // A lazy section can still be blank at the bottom of the previous viewport.
    // Once it becomes visible, replace that edge from the aligned, settled frame.
    private func refreshRevealedContent(_ image: CGImage, signature: Signature, shift: Int) {
        guard let last = strips.last else { return }
        let overlap = min(last.height, frameHeight / 4, frameHeight - shift - fixedTop)
        guard overlap > 0 else { return }
        let start = frameHeight - overlap
        let revealed = (start..<frameHeight).contains { y in
            var before = 0, after = 0
            for x in movingColumns {
                if previous.detail[y * Self.columns + x] != 0 { before += 1 }
                if signature.detail[(y - shift) * Self.columns + x] != 0 { after += 1 }
            }
            return after >= 4 && after > 2 * before
        }
        guard revealed,
              let edge = image.cropping(to: CGRect(x: 0, y: start - shift, width: width, height: overlap)),
              let canvas = CGContext(data: nil, width: width, height: last.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        canvas.draw(last, in: CGRect(x: 0, y: 0, width: width, height: last.height))
        canvas.draw(edge, in: CGRect(x: 0, y: 0, width: width, height: overlap))
        if let updated = canvas.makeImage() {
            strips[strips.count - 1] = updated
            thumbnailScale = 0
        }
    }
    func preview() -> CGImage? {
        if thumbnailStripCount == strips.count { return thumbnail }
        var scale = min(1, 504 / CGFloat(width))
        while CGFloat(height) * scale > 8192 { scale /= 2 }
        let w = max(1, Int(ceil(CGFloat(width) * scale)))
        func boundary(_ y: Int) -> Int { Int(ceil(CGFloat(y) * scale)) }
        let h = max(1, boundary(height))
        guard let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Rebuild from original pixels when the height cap changes resolution.
        // Repeatedly shrinking already-resampled text would accumulate blur.
        let reuse = scale == thumbnailScale
        var end = reuse ? thumbnailHeight : 0
        if reuse, let thumbnail {
            canvas.draw(thumbnail, in: CGRect(x: 0, y: h - thumbnail.height, width: w, height: thumbnail.height))
        }
        for strip in strips.dropFirst(reuse ? thumbnailStripCount : 0) {
            let top = boundary(end)
            end += strip.height
            canvas.draw(strip, in: CGRect(x: 0, y: h - boundary(end), width: w, height: boundary(end) - top))
        }
        guard let result = canvas.makeImage() else { return nil }
        thumbnail = result; thumbnailScale = scale; thumbnailHeight = height; thumbnailStripCount = strips.count
        return result
    }
    func image(maxWidth: Int? = nil, maxHeight: Int? = nil) -> CGImage? {
        let outputWidth = min(width, maxWidth ?? width)
        let scale = min(CGFloat(outputWidth) / CGFloat(width), maxHeight.map { CGFloat($0) / CGFloat(height) } ?? 1)
        let scaledWidth = max(1, Int(ceil(CGFloat(width) * scale)))
        let outputHeight = max(1, Int(ceil(CGFloat(height) * scale)))
        guard let context = CGContext(data: nil, width: scaledWidth, height: outputHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        var y = height
        for strip in strips {
            y -= strip.height
            context.draw(strip, in: CGRect(x: 0, y: y, width: width, height: strip.height))
        }
        return context.makeImage()
    }
}
