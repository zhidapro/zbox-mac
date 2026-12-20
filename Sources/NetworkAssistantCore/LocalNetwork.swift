import Darwin
import Foundation
import SystemConfiguration

public struct LocalAddress: Codable, Sendable, Equatable {
    public let ip: String
    public let interface: String
    public let kind: String
    public let mask, gateway: String?
}

enum LocalNetwork {
    private static let global = "State:/Network/Global/IPv4"
    private static let setup = "Setup:/Network/Global/IPv4"

    static func current() -> LocalAddress? {
        guard let store = SCDynamicStoreCreate(nil, "NetworkAssistant" as CFString, nil, nil),
              let devices = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
        var interfaces = [String: String]()
        for device in devices {
            guard let name = SCNetworkInterfaceGetBSDName(device) as String?,
                  let type = SCNetworkInterfaceGetInterfaceType(device) as String? else { continue }
            interfaces[name] = type
        }
        // Read links, addresses and routers together so an interface change cannot mix snapshots.
        let patterns = ["State:/Network/Service/[^/]+/IPv4$", "State:/Network/Interface/en[0-9]+/(IPv4|Link)$"]
        guard let state = SCDynamicStoreCopyMultiple(store, [global, setup] as CFArray,
                                                    patterns as CFArray) as? [String: [String: Any]] else { return nil }
        return select(interfaces: interfaces, state: state)
    }

    static func select(interfaces: [String: String], state: [String: [String: Any]]) -> LocalAddress? {
        let primary = state[global]?["PrimaryInterface"] as? String
        let primaryService = state[global]?["PrimaryService"] as? String
        let order = state[setup]?["ServiceOrder"] as? [String] ?? []
        let services = (primaryService.map { [$0] } ?? []) + order.filter { $0 != primaryService }
        let active = services.compactMap { state["State:/Network/Service/" + $0 + "/IPv4"] }
        // A VPN may own the default route. In that case use the first active physical service.
        let names = (primary.map { [$0] } ?? []) + active.compactMap { $0["InterfaceName"] as? String }
            + interfaces.keys.sorted()
        for name in names {
            guard name.range(of: #"^en[0-9]+$"#, options: .regularExpression) != nil else { continue }
            let kind: String
            if interfaces[name] == kSCNetworkInterfaceTypeIEEE80211 as String { kind = "wifi" }
            else if interfaces[name] == kSCNetworkInterfaceTypeEthernet as String { kind = "ethernet" }
            else { continue }
            let base = "State:/Network/Interface/" + name
            guard state[base + "/Link"]?["Active"] as? Bool != false,
                  let ipv4 = state[base + "/IPv4"],
                  let addresses = ipv4["Addresses"] as? [String],
                  let fallback = addresses.first(where: usable) else { continue }
            let service = active.first { record in
                guard record["InterfaceName"] as? String == name,
                      let ips = record["Addresses"] as? [String] else { return false }
                return ips.contains { usable($0) && addresses.contains($0) }
            }
            let ip = (service?["Addresses"] as? [String])?.first { usable($0) && addresses.contains($0) } ?? fallback
            let mask = subnetMask(ip, in: ipv4) ?? subnetMask(ip, in: service)
            // Never attach a VPN's gateway or one from a different service to the LAN address.
            let router = service?["Router"] as? String ?? (name == primary && primaryService == nil
                ? state[global]?["Router"] as? String : nil)
            return LocalAddress(ip: ip, interface: name, kind: kind, mask: mask,
                                gateway: router.flatMap { usable($0) && $0 != ip ? $0 : nil })
        }
        return nil
    }

    private static func subnetMask(_ ip: String, in record: [String: Any]?) -> String? {
        guard let ips = record?["Addresses"] as? [String], let index = ips.firstIndex(of: ip),
              let masks = record?["SubnetMasks"] as? [String], masks.indices.contains(index),
              let mask = ipv4(masks[index]), mask != 0, (~mask & (~mask &+ 1)) == 0 else { return nil }
        return masks[index]
    }

    private static func usable(_ ip: String) -> Bool {
        guard let value = ipv4(ip) else { return false }
        let first = value >> 24
        return first > 0 && first != 127 && first < 224 && value >> 16 != 0xa9fe
    }

    private static func ipv4(_ text: String) -> UInt32? {
        var address = in_addr()
        guard !text.utf8.contains(0), inet_pton(AF_INET, text, &address) == 1 else { return nil }
        return address.s_addr.bigEndian
    }
}
