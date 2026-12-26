import Darwin
import DiskArbitration
import Foundation
import IOKit

public struct StorageInfo: Codable, Sendable {
    public struct Volume: Codable, Sendable {
        public let name: String?
        public let mountPath, identifier, fileSystem: String
        public let totalBytes, availableBytes: Int?
        public let isStartup: Bool
        public let isInternal, isRemovable, isSSD: Bool?
        public let connection: String?
    }

    public let volumes: [Volume]

    public static func read() async throws -> Self {
        try Task.checkCancellation()
        // Never stat arbitrary mount paths or enumerate their files. A network volume may be unreachable.
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&buffer, MNT_NOWAIT)
        defer { free(buffer) }
        guard count > 0, let buffer else { throw CocoaError(.fileReadUnknown) }
        let session = DASessionCreate(nil)
        var volumes: [Volume] = []
        for mount in UnsafeBufferPointer(start: buffer, count: Int(count)) {
            try Task.checkCancellation()
            let path = text(mount.f_mntonname)
            guard let identifier = device(source: text(mount.f_mntfromname), path: path, flags: mount.f_flags) else { continue }
            let disk = session.flatMap { DADiskCreateFromBSDName(nil, $0, identifier) }
            let properties = disk.flatMap { DADiskCopyDescription($0) as? [String: Any] } ?? [:]
            let connection = properties[kDADiskDescriptionDeviceProtocolKey as String] as? String
            let model = properties[kDADiskDescriptionDeviceModelKey as String] as? String
            guard connection != "Disk Image", model?.contains("Disk Image") != true else { continue }

            let name = properties[kDADiskDescriptionVolumeNameKey as String] as? String
            let removable = properties[kDADiskDescriptionMediaRemovableKey as String] as? Bool
            let ejectable = properties[kDADiskDescriptionMediaEjectableKey as String] as? Bool
            // Only refresh the startup filesystem directly. The cached block count can lag after large writes.
            var startup = statfs()
            let stats = path == "/" && statfs("/", &startup) == 0 ? startup : mount
            let total = bytes(stats.f_blocks, blockSize: stats.f_bsize)
            let available = bytes(stats.f_bavail, blockSize: stats.f_bsize)
            let fs = text(mount.f_fstypename)
            volumes.append(Volume(
                name: name ?? path.split(separator: "/").last.map(String.init), mountPath: path, identifier: identifier,
                fileSystem: ["exfat": "ExFAT", "hfs": "HFS+", "msdos": "FAT"][fs] ?? fs.uppercased(),
                totalBytes: total, availableBytes: available.flatMap { $0 <= (total ?? Int.max) ? $0 : nil },
                isStartup: path == "/", isInternal: properties[kDADiskDescriptionDeviceInternalKey as String] as? Bool,
                isRemovable: ejectable == true ? true : removable ?? ejectable, isSSD: disk.flatMap(solidState),
                connection: connection
            ))
        }
        return Self(volumes: volumes.sorted { $0.mountPath < $1.mountPath })
    }

    static func device(source: String, path: String, flags: UInt32) -> String? {
        guard flags & UInt32(MNT_LOCAL) != 0,
              source.range(of: #"^/dev/disk[0-9]+(s[0-9]+)*$"#, options: .regularExpression) != nil else { return nil }
        // The sealed startup snapshot is mounted at /. Its APFS Data sibling shares the same capacity.
        if path != "/" {
            guard path.hasPrefix("/Volumes/"), path.split(separator: "/").count == 2,
                  flags & UInt32(MNT_DONTBROWSE | MNT_SNAPSHOT) == 0 else { return nil }
        }
        return String(source.dropFirst("/dev/".count))
    }

    static func bytes(_ blocks: UInt64, blockSize: UInt32) -> Int? {
        let result = blocks.multipliedReportingOverflow(by: UInt64(blockSize))
        guard blockSize != 0, !result.overflow else { return nil }
        return Int(exactly: result.partialValue)
    }

    private static func text<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
    }

    private static func solidState(_ disk: DADisk) -> Bool? {
        let media = DADiskCopyIOMedia(disk)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }
        let flags = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        let properties = IORegistryEntrySearchCFProperty(media, kIOServicePlane, "Device Characteristics" as CFString,
                                                       nil, flags) as? [String: Any]
        switch properties?["Medium Type"] as? String {
        case "Solid State": return true
        case "Rotational": return false
        default: return nil
        }
    }
}
