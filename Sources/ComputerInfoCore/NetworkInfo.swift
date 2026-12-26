import Darwin
import Foundation
import Network
import SystemConfiguration

public struct NetworkInfo: Codable, Sendable {
    public struct Interface: Codable, Sendable {
        public let name, kind: String
        public let isPrimary: Bool
        public let ipv4, ipv6, mask, gateway: String?
        public let dns: [String]
        public let method, mac: String?
        public let mtu, prefixLength: Int?
    }

    public let interfaces: [Interface]

    public static func read() async throws -> Self {
        try Task.checkCancellation()
        guard let store = SCDynamicStoreCreate(nil, "ComputerInfo" as CFString, nil, nil),
              let devices = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { throw CocoaError(.fileReadUnknown) }
        var links = [String: Link]()
        for device in devices {
            guard let name = SCNetworkInterfaceGetBSDName(device) as String?,
                  name.range(of: #"^en[0-9]+$"#, options: .regularExpression) != nil else { continue }
            let type = SCNetworkInterfaceGetInterfaceType(device) as String?
            if type == kSCNetworkInterfaceTypeIEEE80211 as String { links[name] = Link(kind: "wifi") }
            if type == kSCNetworkInterfaceTypeEthernet as String { links[name] = Link(kind: "ethernet") }
        }
        readLinkDetails(&links)
        let keys = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6", "Setup:/Network/Global/IPv4"]
        let patterns = ["State:/Network/Service/[^/]+/(IPv4|IPv6|DNS)$", "Setup:/Network/Service/[^/]+/(IPv4|DNS)$",
                        "State:/Network/Interface/en[0-9]+/(Link|IPv4|IPv6)$"]
        guard let state = SCDynamicStoreCopyMultiple(store, keys as CFArray, patterns as CFArray) as? [String: Record]
        else { throw CocoaError(.fileReadUnknown) }
        try Task.checkCancellation()
        return select(links: links, state: state)
    }

    struct Link {
        let kind: String
        var mac: String?
        var mtu: Int?
    }

    // AF_LINK exposes the current address, including a private Wi-Fi address, without querying the SSID.
    private static func readLinkDetails(_ links: inout [String: Link]) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return }
        defer { freeifaddrs(head) }
        for item in sequence(first: head, next: { $0.pointee.ifa_next }) {
            let entry = item.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == AF_LINK else { continue }
            let name = String(cString: entry.ifa_name)
            guard links[name] != nil else { continue }
            if let mtu = entry.ifa_data?.assumingMemoryBound(to: if_data.self).pointee.ifi_mtu, mtu > 0 {
                links[name]?.mtu = Int(mtu)
            }
            let bytes = UnsafeRawBufferPointer(start: address, count: Int(address.pointee.sa_len))
            guard let header = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data), bytes.count >= header else { continue }
            let link = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_dl.self)
            let start = header + Int(link.pointee.sdl_nlen)
            guard link.pointee.sdl_alen == 6, start + 6 <= bytes.count else { continue }
            let mac = bytes[start..<(start + 6)]
            if mac.contains(where: { $0 != 0 }) {
                links[name]?.mac = mac.map { String(format: "%02x", $0) }.joined(separator: ":")
            }
        }
    }

    typealias Record = [String: Any]

    static func select(links: [String: Link], state: [String: Record]) -> Self {
        let globals = ["IPv4", "IPv6"].compactMap { state["State:/Network/Global/" + $0] }
        let primary = globals.compactMap { $0["PrimaryInterface"] as? String }.first
        let order = state["Setup:/Network/Global/IPv4"]?["ServiceOrder"] as? [String] ?? []
        let services = globals.compactMap { $0["PrimaryService"] as? String } + order
        let names = services.compactMap { id in
            (state["State:/Network/Service/\(id)/IPv4"] ?? state["State:/Network/Service/\(id)/IPv6"])?["InterfaceName"] as? String
        }
        var visited = Set<String>()
        var result = [Interface]()
        for name in [primary].compactMap({ $0 }) + names + links.keys.sorted() {
            let base = "State:/Network/Interface/" + name
            guard visited.insert(name).inserted, let link = links[name], state[base + "/Link"]?["Active"] as? Bool != false
            else { continue }
            let v4 = state[base + "/IPv4"] ?? [:], v6 = state[base + "/IPv6"] ?? [:]

            // Never use the global VPN's gateway or DNS on a physical link. Match both device and address.
            func address(_ family: String, _ record: Record, usable: (String) -> Bool) -> (String?, String?) {
                let ips = (record["Addresses"] as? [String] ?? []).filter(usable)
                for id in services {
                    guard let service = state["State:/Network/Service/\(id)/" + family],
                          service["InterfaceName"] as? String == name,
                          let ip = (service["Addresses"] as? [String])?.first(where: ips.contains) else { continue }
                    return (ip, id)
                }
                return (ips.first, nil)
            }
            let (ipv4, id4) = address("IPv4", v4, usable: usableIPv4)
            let (ipv6, id6) = address("IPv6", v6, usable: usableIPv6)
            guard ipv4 != nil || ipv6 != nil else { continue }
            let service = id4.flatMap { state["State:/Network/Service/\($0)/IPv4"] }
            let router = service?["Router"] as? String
            var gateway = router.flatMap { usableIPv4($0) && $0 != ipv4 ? $0 : nil }
            if ipv4 == nil, let id6, let router6 = state["State:/Network/Service/\(id6)/IPv6"]?["Router"] as? String,
               let ip = IPv6Address(router6), !ip.isAny, !ip.isMulticast, !ip.isLoopback, router6 != ipv6 {
                gateway = router6
            }
            let dns = (id4 ?? id6).flatMap { id in
                ["Setup", "State"].compactMap { domain in
                    state["\(domain):/Network/Service/\(id)/DNS"]?["ServerAddresses"] as? [String]
                }.first { !$0.isEmpty }
            } ?? []
            let method = id4.flatMap { state["Setup:/Network/Service/\($0)/IPv4"]?["ConfigMethod"] as? String }
            let mask: String? = aligned("SubnetMasks", address: ipv4, in: v4)
                ?? aligned("SubnetMasks", address: ipv4, in: service)
            let prefix: Int? = aligned("PrefixLength", address: ipv6, in: v6)
            result.append(Interface(name: name, kind: link.kind, isPrimary: name == primary,
                ipv4: ipv4, ipv6: ipv6, mask: mask.flatMap(validMask), gateway: gateway, dns: dns,
                method: method, mac: link.mac, mtu: link.mtu, prefixLength: prefix.flatMap { (0...128).contains($0) ? $0 : nil }))
        }
        return Self(interfaces: result)
    }

    private static func aligned<T>(_ key: String, address: String?, in record: Record?) -> T? {
        guard let address, let addresses = record?["Addresses"] as? [String], let index = addresses.firstIndex(of: address),
              let values = record?[key] as? [T], values.indices.contains(index) else { return nil }
        return values[index]
    }

    private static func usableIPv4(_ text: String) -> Bool {
        guard !text.utf8.contains(0), let address = IPv4Address(text), let first = address.rawValue.first else { return false }
        return (1..<224).contains(first) && !address.isLoopback && !address.isLinkLocal
    }

    private static func usableIPv6(_ text: String) -> Bool {
        guard !text.utf8.contains(0), let address = IPv6Address(text) else { return false }
        return !address.isLoopback && !address.isLinkLocal && !address.isAny && !address.isMulticast && !address.isIPv4Mapped
    }

    private static func validMask(_ text: String) -> String? {
        var address = in_addr()
        guard !text.utf8.contains(0), inet_pton(AF_INET, text, &address) == 1 else { return nil }
        let mask = address.s_addr.bigEndian
        return mask != 0 && (~mask & (~mask &+ 1)) == 0 ? text : nil
    }
}
