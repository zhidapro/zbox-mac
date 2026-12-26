import AppKit
import IOKit.graphics
import Metal

extension HardwareInfo {
    static func readGPUs() throws -> [GPU] {
        try MTLCopyAllDevices().map { device in
            try Task.checkCancellation()
            let entry = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(device.registryID))
            defer { if entry != IO_OBJECT_NULL { IOObjectRelease(entry) } }
            func number(_ key: String) -> Int? {
                guard entry != IO_OBJECT_NULL,
                      let value = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? Int, value > 0 else { return nil }
                return value
            }
            // A Metal working-set recommendation is not the amount of installed VRAM.
            let vram = device.hasUnifiedMemory ? nil : number("VRAM,totalMB").flatMap {
                $0 <= Int.max >> 20 ? $0 << 20 : nil
            }
            return GPU(name: device.name, cores: number("gpu-core-count"), vramBytes: vram,
                       unified: device.hasUnifiedMemory)
        }
    }

    private struct Screen: Sendable {
        let name: String
        let maxHz: Int
        let variable: Bool
    }

    @MainActor private static func screenNames() -> [CGDirectDisplayID: Screen] {
        var result = [CGDirectDisplayID: Screen]()
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            result[id.uint32Value] = Screen(name: screen.localizedName, maxHz: screen.maximumFramesPerSecond,
                                            variable: screen.minimumRefreshInterval != screen.maximumRefreshInterval)
        }
        return result
    }

    static func readDisplays() async throws -> [Display] {
        try Task.checkCancellation()
        let screens = await screenNames()
        // NSScreen alone does not enumerate secondary members of a mirror set.
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return try ids.prefix(Int(count)).compactMap { id -> Display? in
            try Task.checkCancellation()
            let mirrored = CGDisplayIsInMirrorSet(id) != 0
            guard mirrored || CGDisplayIsActive(id) != 0 else { return nil }
            let screen = screens[id]
            let current = CGDisplayCopyDisplayMode(id)
            let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
            let modes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]
            // A scaled framebuffer may exceed the physical panel size. Only mark
            // a mode as native when the driver identifies it explicitly.
            let native = modes?.first { ($0.ioFlags & UInt32(kDisplayModeNativeFlag)) != 0 }
            let mode = native ?? current
            let hz = Int(exactly: (current?.refreshRate ?? 0).rounded())
            return Display(name: screen?.name, width: mode?.pixelWidth, height: mode?.pixelHeight,
                           refreshHz: screen?.variable == true ? nil : hz.flatMap { $0 > 0 ? $0 : nil },
                           maxRefreshHz: screen.flatMap { $0.maxHz > 0 ? $0.maxHz : nil },
                           builtIn: CGDisplayIsBuiltin(id) != 0, main: CGDisplayIsMain(id) != 0,
                           mirrored: mirrored, native: native != nil)
        }.sorted { $0.main && !$1.main }
    }
}
