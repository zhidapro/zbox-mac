import AppKit
import XCTest
import ToolboxUI
@testable import zBox

@MainActor
final class LightAppHoverTests: XCTestCase {
    private class PointerWindow: NSWindow {
        var pointer = NSPoint(x: 20, y: 20)
        override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
        override var isKeyWindow: Bool { true }
    }

    func testMovingBetweenCardsRestoresPreviousIconAndLateExitKeepsCurrentCard() throws {
        _ = NSApplication.shared
        let first = CardButton(action: {}), second = DiscoveryCard()
        let normal = NSImage(size: NSSize(width: 2, height: 2)), hover = NSImage(size: NSSize(width: 3, height: 3))
        let firstIcon = NSImageView(), secondIcon = NSImageView()
        firstIcon.image = normal; secondIcon.image = normal
        first.hoverState.configure(firstIcon, hoverImage: hover); second.hoverState.configure(secondIcon, hoverImage: hover)
        first.hoverState.setHovered(true)
        XCTAssertTrue(firstIcon.image === hover)
        second.hoverState.setHovered(true)
        XCTAssertFalse(first.hoverState.hovered); XCTAssertTrue(firstIcon.image === normal)
        XCTAssertTrue(second.hoverState.hovered); XCTAssertTrue(secondIcon.image === hover)
        first.hoverState.setHovered(false)
        XCTAssertTrue(second.hoverState.hovered)
        second.hoverState.setHovered(false)
        XCTAssertFalse(second.hoverState.hovered); XCTAssertTrue(secondIcon.image === normal)
    }

    func testTrackingRefreshClearsOnLeaveClippingRemovalAndWindowDeactivation() throws {
        _ = NSApplication.shared
        let window = PointerWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.orderFront(nil)
        defer { window.close() }
        let clip = NSClipView(frame: NSRect(x: 0, y: 0, width: 240, height: 100))
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 400))
        window.contentView?.addSubview(clip); clip.documentView = document
        let card = DiscoveryCard(); card.frame = NSRect(x: 0, y: 0, width: 200, height: 80); document.addSubview(card)
        card.updateTrackingAreas()
        XCTAssertTrue(card.hoverState.hovered)
        XCTAssertTrue(card.trackingAreas.contains { $0.owner as AnyObject? === card && $0.rect == card.bounds.intersection(card.visibleRect) })
        window.pointer = card.convert(NSPoint(x: card.bounds.maxX + 20, y: 20), to: nil); card.hoverState.refresh()
        XCTAssertFalse(card.hoverState.hovered)
        window.pointer = card.convert(NSPoint(x: 20, y: 20), to: nil); card.hoverState.refresh()
        XCTAssertTrue(card.hoverState.hovered)
        clip.setBoundsOrigin(NSPoint(x: 0, y: 120)); card.updateTrackingAreas()
        XCTAssertFalse(card.hoverState.hovered)
        clip.setBoundsOrigin(.zero); card.updateTrackingAreas()
        XCTAssertTrue(card.hoverState.hovered)
        LightAppHover.clear(in: window)
        XCTAssertFalse(card.hoverState.hovered)
        card.hoverState.refresh(); XCTAssertTrue(card.hoverState.hovered)
        card.removeFromSuperview()
        XCTAssertFalse(card.hoverState.hovered)
    }

    func testInstalledAndDiscoveryCardsChangeFillButKeepBorderAcrossAppearances() throws {
        _ = NSApplication.shared
        let savedSkin = Style.skin
        let savedAppearance = NSApp.appearance
        defer { Style.setSkin(savedSkin); NSApp.appearance = savedAppearance }
        func pixels(_ view: NSView) throws -> NSBitmapImageRep {
            let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            view.draw(view.bounds)
            NSGraphicsContext.restoreGraphicsState()
            return image
        }
        for skin in ["classic", "clear-sky", "warm-workbench", "rose-white", "lavender", "minimal"] {
            Style.setSkin(skin)
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                NSApp.appearance = NSAppearance(named: appearance)
                try XCTUnwrap(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
                    let installed = CardButton(action: {}); installed.lightApp = true
                    let discovery = DiscoveryCard(Style.surface, border: Style.line, radius: 10)
                    for (view, state) in [(installed as NSView, installed.hoverState), (discovery as NSView, discovery.hoverState)] {
                        view.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
                        let normal = try! pixels(view)
                        state.setHovered(true)
                        let hover = try! pixels(view)
                        XCTAssertNotEqual(normal.colorAt(x: 100, y: 50), hover.colorAt(x: 100, y: 50), "\(skin) \(appearance)")
                        // Lavender's discovery card has a shadow and no stroke; preserve that outline.
                        if view !== discovery || !Style.colorIcons || skin != "lavender" {
                            XCTAssertEqual(normal.colorAt(x: 0, y: 50), hover.colorAt(x: 0, y: 50), "\(skin) \(appearance)")
                        } else {
                            XCTAssertEqual(normal.colorAt(x: 0, y: 50)?.alphaComponent, hover.colorAt(x: 0, y: 50)?.alphaComponent)
                        }
                        state.setHovered(false)
                        XCTAssertEqual(normal.colorAt(x: 100, y: 50), try! pixels(view).colorAt(x: 100, y: 50))
                    }
                }
            }
        }
    }
}
