import XCTest
@testable import NetworkAssistantCore

final class LocalNetworkTests: XCTestCase {
    private let devices = ["en0": "IEEE80211", "en2": "Ethernet", "utun1": "VPN"]
    private let primary = "State:/Network/Global/IPv4"
    private let wifi = "State:/Network/Interface/en0/IPv4"
    private let wifiService = "State:/Network/Service/wifi/IPv4"

    private var snapshot: [String: [String: Any]] {
        [
            primary: ["PrimaryInterface": "en0", "PrimaryService": "wifi", "Router": "192.168.7.1"],
            "Setup:/Network/Global/IPv4": ["ServiceOrder": ["wired", "wifi"]],
            "State:/Network/Interface/en0/Link": ["Active": true],
            wifi: ["Addresses": ["192.168.7.9"], "SubnetMasks": ["255.255.255.0"]],
            wifiService: ["InterfaceName": "en0", "Addresses": ["192.168.7.9"], "Router": "192.168.7.1"],
            "State:/Network/Interface/en2/Link": ["Active": true],
            "State:/Network/Interface/en2/IPv4": ["Addresses": ["10.0.0.22"], "SubnetMasks": ["255.255.0.0"]],
            "State:/Network/Service/wired/IPv4": ["InterfaceName": "en2", "Addresses": ["10.0.0.22"], "Router": "10.0.0.1"]
        ]
    }

    func testPrimaryWifiBeatsServiceOrderAndSelectsMatchingAliasMask() {
        var state = snapshot
        state[wifi] = ["Addresses": ["10.12.0.2", "192.168.7.9"], "SubnetMasks": ["255.0.0.0", "255.255.255.0"]]
        let result = LocalNetwork.select(interfaces: devices, state: state)
        XCTAssertEqual(result, LocalAddress(ip: "192.168.7.9", interface: "en0", kind: "wifi",
                                            mask: "255.255.255.0", gateway: "192.168.7.1"))
    }

    func testTunnelUsesFirstActivePhysicalServiceAndItsRouter() {
        var state = snapshot
        state[primary] = ["PrimaryInterface": "utun1", "PrimaryService": "vpn", "Router": "10.100.0.1"]
        state["State:/Network/Interface/utun1/IPv4"] = ["Addresses": ["10.100.0.2"]]
        state["State:/Network/Service/vpn/IPv4"] = ["InterfaceName": "utun1", "Addresses": ["10.100.0.2"]]
        let wired = LocalNetwork.select(interfaces: devices, state: state)
        XCTAssertEqual(wired, LocalAddress(ip: "10.0.0.22", interface: "en2", kind: "ethernet",
                                           mask: "255.255.0.0", gateway: "10.0.0.1"))
        state["State:/Network/Interface/en2/Link"] = ["Active": false]
        state[wifiService]?["Router"] = nil
        let wireless = LocalNetwork.select(interfaces: devices, state: state)
        XCTAssertEqual(wireless?.interface, "en0")
        XCTAssertNil(wireless?.gateway)
    }

    func testStaleNetworkServiceDoesNotSupplyGatewayOrMask() {
        var state = snapshot
        state[wifi] = ["Addresses": ["172.16.4.9"], "SubnetMasks": ["255.0.255.0"]]
        state[wifiService]?["SubnetMasks"] = ["255.255.255.0"]
        let result = LocalNetwork.select(interfaces: devices, state: state)
        XCTAssertEqual(result?.ip, "172.16.4.9")
        XCTAssertNil(result?.mask)
        XCTAssertNil(result?.gateway)
    }

    func testNoPhysicalAddressRejectsVirtualInterfacesAndUnusableValues() {
        var state = snapshot
        state["State:/Network/Interface/en2/Link"] = ["Active": false]
        for name in ["lo0", "awdl0", "utun1", "bridge0", "en8"] {
            state["State:/Network/Interface/" + name + "/IPv4"] = ["Addresses": ["10.1.0.1"]]
        }
        var candidates = devices
        candidates["awdl0"] = "IEEE80211"
        candidates["bridge0"] = "Ethernet"
        candidates["en8"] = "VPN"
        for value in ["", "127.0.0.1", "169.254.9.8", "0.0.0.0", "224.0.0.1", "255.255.255.255",
                      "fe80::1", "10.0.0.1\0extra"] {
            state[wifi] = ["Addresses": [value]]
            XCTAssertNil(LocalNetwork.select(interfaces: candidates, state: state))
        }
        XCTAssertNil(LocalNetwork.select(interfaces: devices, state: [:]))
    }
}
