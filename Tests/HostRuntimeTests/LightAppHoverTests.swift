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

    func testHomeHoverRequiresMovementAndClearsBeforeOpening() throws {
        _ = NSApplication.shared
        let window = PointerWindow(contentRect: NSRect(x: 0, y: 0, width: 976, height: 120), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let normal = NSImage(size: NSSize(width: 2, height: 2)), hover = NSImage(size: NSSize(width: 3, height: 3))
        func tile(_ id: String, y: CGFloat) -> LauncherTile {
            let view = LauncherTile(id: id, name: id, icon: "box", imageForState: { active in active ? hover : normal },
                                    shortcut: ("", false, ""), shortcutUnavailable: false, showsShortcut: false)
            view.setFrameOrigin(NSPoint(x: 0, y: y))
            window.contentView?.addSubview(view)
            return view
        }
        let first = tile("first", y: 0), second = tile("second", y: 60)
        let firstIcon = try XCTUnwrap(first.subviews.first { $0 is NSImageView } as? NSImageView)
        let secondIcon = try XCTUnwrap(second.subviews.first { $0 is NSImageView } as? NSImageView)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            if type == .mouseEntered || type == .mouseExited {
                return try XCTUnwrap(NSEvent.enterExitEvent(with: type, location: window.pointer, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
            }
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: window.pointer, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        }
        func move(to y: CGFloat) {
            window.pointer.y = y
            LauncherTile.trackPointer(in: window, at: window.pointer)
        }
        window.orderFront(nil)
        first.updateTrackingAreas(); second.updateTrackingAreas()
        first.mouseEntered(with: try event(.mouseEntered))
        XCTAssertTrue(firstIcon.image === normal && secondIcon.image === normal)
        XCTAssertTrue(first.trackingAreas.contains { $0.rect == first.bounds.intersection(first.visibleRect) })
        move(to: 21)
        XCTAssertTrue(firstIcon.image === hover)
        move(to: 80)
        XCTAssertTrue(firstIcon.image === normal && secondIcon.image === hover)
        first.mouseExited(with: try event(.mouseExited))
        XCTAssertTrue(secondIcon.image === hover)

        var opened = false
        second.open = { opened = true; XCTAssertTrue(secondIcon.image === normal) }
        second.mouseDown(with: try event(.leftMouseDown))
        XCTAssertTrue(secondIcon.image === normal)
        second.mouseUp(with: try event(.leftMouseUp))
        XCTAssertTrue(opened)
        second.updateTrackingAreas()
        second.mouseEntered(with: try event(.mouseEntered))
        move(to: 81)
        XCTAssertTrue(secondIcon.image === normal)
        move(to: 55)
        move(to: 80)
        XCTAssertTrue(secondIcon.image === hover)
        LightAppHover.clear(in: window)
        XCTAssertTrue(secondIcon.image === normal)
        first.setHovered(true)
        first.removeFromSuperview()
        XCTAssertTrue(firstIcon.image === normal)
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

    func testInstalledAppButtonExtendsToVersionColumnInset() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(), id = "official.recording"
        host.preferences.language = "zh-CN"
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        host.runtime.states[id] = PluginState(installed: true, enabled: true, version: "1.6.16")
        let window = HostWindow(host: host)
        defer { window.close() }
        window.navigate("my")
        let content = try XCTUnwrap(window.contentView)
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let controls = views(content)
        let app = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "market.app." + id } as? CardButton)
        let version = try XCTUnwrap(controls.first { ($0 as? NSTextField)?.stringValue == "1.6.16" })
        for width in [window.minSize.width, 1014, 1200] {
            window.setContentSize(NSSize(width: width, height: 650))
            content.layoutSubtreeIfNeeded()
            let buttonFrame = app.convert(app.bounds, to: content.superview)
            let versionFrame = version.convert(version.bounds, to: content.superview)
            XCTAssertLessThan(buttonFrame.maxX, versionFrame.minX)
            XCTAssertTrue(content.hitTest(NSPoint(x: versionFrame.minX - 20, y: buttonFrame.midY)) === app)
            XCTAssertFalse(content.hitTest(NSPoint(x: versionFrame.minX + 2, y: buttonFrame.midY)) === app)
        }
    }

    func testOnlyDiscoveryCardChangesFillOnHoverAcrossAppearances() throws {
        _ = NSApplication.shared
        let savedAppearance = NSApp.appearance
        defer { NSApp.appearance = savedAppearance }
        func pixels(_ view: NSView) throws -> NSBitmapImageRep {
            let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            view.draw(view.bounds)
            NSGraphicsContext.restoreGraphicsState()
            return image
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSApp.appearance = NSAppearance(named: appearance)
            try XCTUnwrap(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
                let installed = CardButton(action: {}); installed.lightApp = true
                let discovery = DiscoveryCard(Style.surface, border: Style.line, radius: 7)
                for (view, state) in [(installed as NSView, installed.hoverState), (discovery as NSView, discovery.hoverState)] {
                    view.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
                    let normal = try! pixels(view)
                    state.setHovered(true)
                    let hover = try! pixels(view)
                    if view === installed {
                        XCTAssertEqual(normal.colorAt(x: 100, y: 50), hover.colorAt(x: 100, y: 50), "\(appearance)")
                    } else {
                        XCTAssertNotEqual(normal.colorAt(x: 100, y: 50), hover.colorAt(x: 100, y: 50), "\(appearance)")
                    }
                    XCTAssertEqual(normal.colorAt(x: 0, y: 50), hover.colorAt(x: 0, y: 50), "\(appearance)")
                    state.setHovered(false)
                    XCTAssertEqual(normal.colorAt(x: 100, y: 50), try! pixels(view).colorAt(x: 100, y: 50))
                }
            }
        }
    }
}
