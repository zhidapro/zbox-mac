import XCTest
@testable import ComputerInfoCore

final class NetworkTests: XCTestCase {
    private let links = ["en0": NetworkInfo.Link(kind: "wifi", mac: "02:00:00:00:01:02", mtu: 1500),
                         "en2": NetworkInfo.Link(kind: "ethernet")]
    private let wifi = "State:/Network/Interface/en0/"
    private let service = "State:/Network/Service/wifi/"
    private let global = "State:/Network/Global/IPv4"

    private var records: [String: NetworkInfo.Record] {
        [
            global: ["PrimaryInterface": "en0", "PrimaryService": "wifi"],
            "Setup:/Network/Global/IPv4": ["ServiceOrder": ["wired", "wifi"]],
            "Setup:/Network/Service/wifi/IPv4": ["ConfigMethod": "DHCP"],
            wifi + "IPv4": ["Addresses": ["10.1.2.3", "192.168.1.28"], "SubnetMasks": ["255.0.0.0", "255.255.255.0"]],
            service + "IPv4": ["InterfaceName": "en0", "Addresses": ["192.168.1.28"], "Router": "192.168.1.1"],
            service + "DNS": ["ServerAddresses": ["192.168.1.1", "2001:db8::1"]],
            "State:/Network/Interface/en2/IPv4": ["Addresses": ["10.0.0.2"]],
            "State:/Network/Service/wired/IPv4": ["InterfaceName": "en2", "Addresses": ["10.0.0.2"], "Router": "10.0.0.1"]
        ]
    }

    func testPrimaryFirstWithInterfaceSpecificSettingsAndAddressAlignedMask() {
        let result = NetworkInfo.select(links: links, state: records).interfaces
        XCTAssertEqual(result.map(\.name), ["en0", "en2"])
        XCTAssertEqual(result.map(\.isPrimary), [true, false])
        XCTAssertEqual(result.first?.ipv4, "192.168.1.28")
        XCTAssertEqual(result.first?.mask, "255.255.255.0")
        XCTAssertEqual(result.first?.method, "DHCP")
        XCTAssertEqual(result.first?.dns, ["192.168.1.1", "2001:db8::1"])
        XCTAssertEqual(result.last?.dns, [])
        XCTAssertEqual(result.last?.gateway, "10.0.0.1")
    }

    func testNoVPNOrStaleServiceMixing() throws {
        var state = records
        state[global] = ["PrimaryInterface": "utun0", "PrimaryService": "vpn", "Router": "10.9.0.1"]
        state["State:/Network/Service/vpn/IPv4"] = ["InterfaceName": "utun0", "Addresses": ["10.9.0.2"]]
        state["State:/Network/Interface/en2/Link"] = ["Active": false]
        state[wifi + "IPv4"] = ["Addresses": ["10.2.3.4"], "SubnetMasks": ["255.0.255.0"]]
        let interfaces = NetworkInfo.select(links: links, state: state).interfaces
        XCTAssertEqual(interfaces.count, 1)
        let link = try XCTUnwrap(interfaces.first)
        XCTAssertFalse(link.isPrimary)
        XCTAssertNil(link.gateway)
        XCTAssertNil(link.method)
        XCTAssertNil(link.mask)
        XCTAssertTrue(link.dns.isEmpty)
    }

    func testEmptyDNSOverrideFallsBackToServiceResolvers() {
        var state = records
        state["Setup:/Network/Service/wifi/DNS"] = ["ServerAddresses": [String]()]
        XCTAssertEqual(NetworkInfo.select(links: links, state: state).interfaces.first?.dns, ["192.168.1.1", "2001:db8::1"])
        state["Setup:/Network/Service/wifi/DNS"] = ["ServerAddresses": ["192.0.2.53"]]
        XCTAssertEqual(NetworkInfo.select(links: links, state: state).interfaces.first?.dns, ["192.0.2.53"])
    }

    func testIPv6OnlyKeepsLinkLocalRouterAndMatchesCorrectPrefix() throws {
        let state: [String: NetworkInfo.Record] = [
            "State:/Network/Global/IPv6": ["PrimaryInterface": "en0", "PrimaryService": "wifi"],
            wifi + "IPv6": ["Addresses": ["fe80::2", "2001:db8::28"], "PrefixLength": [64, 56]],
            service + "IPv6": ["InterfaceName": "en0", "Addresses": ["2001:db8::28"], "Router": "fe80::1"],
            service + "DNS": ["ServerAddresses": ["2001:db8::1"]]
        ]
        let link = try XCTUnwrap(NetworkInfo.select(links: links, state: state).interfaces.first)
        XCTAssertTrue(link.isPrimary)
        XCTAssertNil(link.ipv4)
        XCTAssertEqual(link.ipv6, "2001:db8::28")
        XCTAssertEqual(link.prefixLength, 56)
        XCTAssertEqual(link.gateway, "fe80::1")
        XCTAssertEqual(link.dns, ["2001:db8::1"])
    }

    func testUnusableAndLinkLocalOnlyDoNotCountAsConnected() {
        let state: [String: NetworkInfo.Record] = [
            wifi + "IPv4": ["Addresses": ["0.0.0.0", "169.254.1.2", "127.0.0.1", "224.0.0.1", "10.1.2.3\0junk"]],
            wifi + "IPv6": ["Addresses": ["::", "::1", "fe80::1", "ff02::1", "::ffff:192.168.0.1"]]
        ]
        XCTAssertTrue(NetworkInfo.select(links: links, state: state).interfaces.isEmpty)
    }
}
