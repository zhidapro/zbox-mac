import CoreGraphics
import ScreenshotSupport

/// All image extents are integral backing pixels. The transform maps editable source
/// coordinates onto the subject, independently of the surrounding output canvas.
struct CaptureCompositionPreview {
    let outputSize: CGSize
    let canvas: CGRect
    let subject: CGRect
    let sourceToView: CGAffineTransform
    let maximumDimension: Int

    init(layout: ScreenshotLayout, selection: CGRect, available: CGRect, backingScale: CGFloat) {
        outputSize = CGSize(width: layout.width, height: layout.height)
        let fit = min(1, floor(available.width * backingScale) / CGFloat(layout.width),
                      floor(available.height * backingScale) / CGFloat(layout.height))
        maximumDimension = max(1, Int((CGFloat(max(layout.width, layout.height)) * fit).rounded(.down)))
        let raster = layout.raster(maximumDimension: maximumDimension)
        let width = CGFloat(raster.width) / backingScale, height = CGFloat(raster.height) / backingScale
        let body = raster.captureRect.applying(CGAffineTransform(scaleX: 1 / backingScale, y: 1 / backingScale))
        func aligned(_ value: CGFloat, _ minValue: CGFloat, _ maxValue: CGFloat) -> CGFloat {
            min(max((value * backingScale).rounded(), ceil(minValue * backingScale)), floor(maxValue * backingScale)) / backingScale
        }
        let x = aligned(selection.midX - body.midX, available.minX, available.maxX - width)
        let y = aligned(selection.midY - body.midY, available.minY, available.maxY - height)
        canvas = CGRect(x: x, y: y, width: width, height: height)
        subject = body.offsetBy(dx: x, dy: y)
        let sx = subject.width / selection.width, sy = subject.height / selection.height
        sourceToView = CGAffineTransform(a: sx, b: 0, c: 0, d: sy,
                                         tx: subject.minX - selection.minX * sx, ty: subject.minY - selection.minY * sy)
    }
}
