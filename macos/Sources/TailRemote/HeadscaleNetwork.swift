import Foundation

/// Never trust a network just because the Tailscale client switched accounts.
struct HeadscaleNetwork: Equatable, Sendable {
    let name: String
    let suffix: String

    init?(name: String, suffix: String) {
        let dns = suffix.lowercased()
        guard !name.isEmpty, name.utf8.count <= 255, MeshDiscovery.label(name) == name,
            !dns.isEmpty, dns.utf8.count <= 253,
            dns.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                $0.range(of: "^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$", options: .regularExpression) != nil
                    && $0.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
            })
        else { return nil }
        self.name = name
        self.suffix = dns
    }

    init?(_ dict: [String: Any]?) {
        guard let name = dict?["Name"] as? String, let suffix = dict?["MagicDNSSuffix"] as? String else { return nil }
        self.init(name: name, suffix: suffix)
    }

    // Keep the private build profile and migrate the old single selection independently.
    static var bundled: Self? {
        guard let url = Bundle.main.url(forResource: "HeadscaleNetwork", withExtension: "plist"),
            let bytes = try? Data(contentsOf: url),
            let config = try? PropertyListSerialization.propertyList(from: bytes, format: nil)
        else { return nil }
        return Self(config as? [String: Any])
    }

    static var legacy: Self? { Self(UserDefaults.standard.dictionary(forKey: "TrustedTailnet")) }

    static func remember(scope: URL) {
        let defaults = UserDefaults.standard
        var keys = Set(defaults.stringArray(forKey: "TrustedMeshScopes") ?? [])
        keys.insert(scope.lastPathComponent)
        defaults.set(keys.sorted(), forKey: "TrustedMeshScopes")
    }

    static var savedScopes: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "TrustedMeshScopes") ?? [])
    }

    func isHosted(control: String?) -> Bool {
        guard let control, suffix.hasSuffix(".ts.net") else { return false }
        return [
            "https://controlplane.tailscale.com", "https://login.tailscale.com",
            "https://controlplane.tailscale.com/", "https://login.tailscale.com/",
        ].contains(control)
    }

    func accepts(host: String) -> Bool {
        guard let first = host.firstIndex(of: "."), host.count <= 253,
            String(host[host.index(after: first)...]) == suffix
        else { return false }
        let label = String(host[..<first])
        return HeadscaleNetwork(name: name, suffix: label) != nil && label == label.lowercased()
    }
}
