import CryptoKit
import Foundation

/// Wake data and port overrides must never follow a recycled node ID across networks.
struct MeshPreferences: Sendable, Equatable {
    var port: Int = Int(DirectNetworkConfig.defaultPort)
    var manualLAN: LANInterface?

    static func url(network: HeadscaleNetwork, owner: String, device: String, stableID: String? = nil) -> URL {
        var parts = [network.name, network.suffix, owner, device]
        if let stableID, !stableID.isEmpty { parts.append(stableID) }
        let material = parts.joined(separator: "\u{0}")
        let digest = SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
        return SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("mesh-\(digest).json")
    }

    static func manualInterface(mac: String, address: String) -> LANInterface? {
        guard let normalized = WakeOnLAN.normalizeMAC(mac), let first = WakeOnLAN.parseMAC(mac)?.first,
            first & 1 == 0, normalized != "00:00:00:00:00:00",
            let ip = address.split(separator: "/").first.map(String.init),
            let raw = WakeOnLAN.parseIPv4(ip), let cidr = WakeOnLAN.parseCIDR(address),
            let subnet = WakeOnLAN.computeSubnet(ip: raw, mask: cidr.mask),
            raw != subnet.network, raw != subnet.broadcast
        else { return nil }
        // Only RFC 1918 subnets may be entered manually, never an overlay/public broadcast.
        let ranges: [(UInt32, UInt32)] = [
            (0x0a00_0000, 0x0aff_ffff), (0xac10_0000, 0xac1f_ffff), (0xc0a8_0000, 0xc0a8_ffff),
        ]
        guard ranges.contains(where: { subnet.network >= $0.0 && subnet.broadcast <= $0.1 }) else { return nil }
        return LANInterface(
            mac: normalized, ip: ip, broadcast: WakeOnLAN.formatIPv4(subnet.broadcast), subnet: subnet.cidr)
    }

    static func load(_ url: URL) -> [String: MeshPreferences] {
        let records = SettingsStore.readDictionary(from: url)["options"] as? [String: [String: Any]] ?? [:]
        return records.mapValues { dict in
            var result = Self()
            if let port = dict["port"] as? Int, DirectNetworkConfig.isValidPort(port) { result.port = port }
            if let mac = dict["mac"] as? String, let address = dict["address"] as? String {
                result.manualLAN = manualInterface(mac: mac, address: address)
            }
            return result
        }
    }

    func save(id: String, to url: URL) throws {
        guard DirectNetworkConfig.isValidPort(port) else { throw DiscoveryIssue.invalid }
        try SettingsStore.update(at: url) { root in
            var options = root["options"] as? [String: [String: Any]] ?? [:]
            var row: [String: Any] = ["port": port]
            if let lan = manualLAN {
                row["mac"] = lan.mac
                row["address"] = lan.hostCIDR
            }
            options[id] = row
            root["options"] = options
        }
    }
}

extension LANInterface {
    var hostCIDR: String { ip + "/" + (subnet.split(separator: "/").last.map(String.init) ?? "") }
}
