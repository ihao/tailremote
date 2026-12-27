import Foundation

enum HeadscaleChecks {
    static func run() throws {
        let me: [String: Any] = [
            "ID": "own", "HostName": "Self", "OS": "macOS", "TailscaleIPs": ["100.99.1.3"], "UserID": 1, "Online": true,
            "DNSName": "self.mesh.example.test.",
        ]
        func node(_ i: Int, _ os: String, _ online: Bool, _ owner: Int = 1) -> [String: Any] {
            [
                "ID": String(i), "HostName": "host-\(i)", "UserID": owner, "OS": os, "TailscaleIPs": ["100.99.1.\(i)"],
                "Online": online, "DNSName": "host-\(i).mesh.example.test.",
            ]
        }
        var n: [String: Any] = [
            "BackendState": "Running", "TUN": true, "Self": me, "CertDomains": NSNull(),
            "CurrentTailnet": ["Name": "control.example.test", "MagicDNSSuffix": "mesh.example.test"],
            "Peer": [
                "p1": node(5, "windows", true), "p2": node(6, "iOS", true), "p3": node(7, "macOS", false),
                "p4": node(8, "linux", true, 2), "p5": node(9, "other", true),
            ],
        ]
        func read() throws -> Mesh {
            try MeshDiscovery.parse(
                JSONSerialization.data(withJSONObject: n),
                trusted: HeadscaleNetwork(name: "control.example.test", suffix: "mesh.example.test"))
        }
        let first = try read()
        precondition(!first.nativeHTTPS && first.peers.count == 5 && first.peers.filter(\.online).count == 4)
        precondition(first.peers.filter { $0.service == .checking }.count == 1)
        precondition(first.peers.filter { $0.service == .visible }.count == 3)
        precondition(first.peers.allSatisfy { $0.url == nil })
        n["CertDomains"] = ["self.mesh.example.test"]
        let second = try read()
        precondition(second.nativeHTTPS && second.peers == first.peers)
        n["CurrentTailnet"] = ["Name": "example.org", "MagicDNSSuffix": "mesh.example.test"]
        let unknown = try read()
        precondition(!unknown.trusted && !unknown.nativeHTTPS && unknown.peers.count == first.peers.count)
        precondition(unknown.peers.allSatisfy { !$0.eligible && $0.url == nil })
        precondition(MeshDiscovery.vpnAddress(["127.0.0.1", "100.64.99.256", "100.128.1.3", "100.64.1.0/path"]) == nil)
        precondition(MeshDiscovery.vpnAddress(["::1", "100.99.1.5"]) == "100.99.1.5")
        let code = DirectNetworkConfig.generateToken()
        precondition(DirectNetworkConfig.isShortToken(code))
        precondition(DirectNetworkConfig.tokenMatches(code.lowercased(), expected: code))
        precondition(!DirectNetworkConfig.tokenMatches("?", expected: code))
        precondition(
            DirectNetwork.qrURL(ip: "100.99.1.3", port: 7444, token: code).hasPrefix("HTTP://100.99.1.3:7444/T/"))
        precondition(DirectNetwork.isPrivatePeer("100.99.1.3") && DirectNetwork.isPrivatePeer("192.168.1.2"))
        precondition(!DirectNetwork.isPrivatePeer("8.8.8.8") && !DirectNetwork.isPrivatePeer("100.128.0.1"))
        precondition(TSAccess.localPort == 17582 && !DirectNetworkConfig.isValidPort(17582))
        precondition(!DirectNetworkConfig.isValidPort(7443) && DirectNetworkConfig.isValidPort(7444))
        precondition(LocalKeyStore.isValidKey(LocalKeyStore.generateKey()))
        precondition(
            DirectNetworkConfig(dictionary: DirectNetworkConfig(enabled: true, token: code).dictionary)?.token == code)
        n["CurrentTailnet"] = ["Name": "control.example.test", "MagicDNSSuffix": "mesh.example.test"]
        try checkDetails(n, base: first)
        try checkAccountSwitch(n)
        try checkUpdates()
        n["TUN"] = false
        do {
            _ = try read()
            preconditionFailure()
        } catch DiscoveryIssue.connection {}
    }

    private static func checkDetails(_ input: [String: Any], base: Mesh) throws {
        let trust = HeadscaleNetwork(name: "control.example.test", suffix: "mesh.example.test")!
        precondition(trust.accepts(host: "machine.mesh.example.test"))
        for invalid in [
            "bad.host.mesh.example.test", "bad/host.mesh.example.test", "machine.mesh.example.test.evil",
            "-host.mesh.example.test",
        ] {
            precondition(!trust.accepts(host: invalid))
        }
        let encoded = try JSONSerialization.data(withJSONObject: input)
        let visible = try MeshDiscovery.parse(encoded, trusted: nil)
        precondition(!visible.trusted && !visible.nativeHTTPS && visible.peers.allSatisfy { !$0.eligible })
        let approved = try MeshDiscovery.parse(encoded, trusted: nil, approved: [visible.scope.lastPathComponent])
        precondition(approved.trusted && approved.nativeHTTPS)
        var state = input
        var nodes = state["Peer"] as! [String: [String: Any]]
        nodes["p1"]!["Active"] = true
        nodes["p1"]!["Relay"] = "test"
        nodes["p3"]!["LastSeen"] = "2026-01-02T00:00:00Z"
        nodes["p4"]!["Tags"] = ["tag:demo"]
        nodes["p4"]!["UserID"] = 1
        state["Peer"] = nodes
        func parse() throws -> Mesh {
            try MeshDiscovery.parse(JSONSerialization.data(withJSONObject: state), trusted: trust)
        }
        let mesh = try parse()
        precondition(mesh.peers.count == base.peers.count)
        precondition(mesh.peers.first(where: { $0.id == "8" })?.service == .visible)
        var online = mesh.peers.first(where: { $0.id == "5" })!
        var asleep = mesh.peers.first(where: { $0.id == "7" })!
        precondition(online.networkPath == "relay:test" && asleep.desktop.lastSeen != nil)
        precondition(!asleep.desktop.canWake)
        nodes["p1"]!["Active"] = false
        state["Peer"] = nodes
        let idle = try parse()
        precondition(idle.peers.first(where: { $0.id == "5" })?.networkPath == nil)
        nodes["p1"]!["CurAddr"] = "192.0.2.1:1234"
        nodes["p1"]!["Active"] = true
        state["Peer"] = nodes
        let direct = try parse()
        precondition(direct.peers.first(where: { $0.id == "5" })?.networkPath == "direct")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tailremote-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("mesh.json")
        let mac = "02:11:22:33:44:55"
        let adapter = MeshPreferences.manualInterface(mac: mac, address: "192.168.1.20/24")!
        precondition(adapter.broadcast == "192.168.1.255")
        for address in ["192.168.1.255/24", "192.168.1.0/24", "192.168.1.1/8", "8.8.8.8/24", "10.1.1.1/32"] {
            precondition(MeshPreferences.manualInterface(mac: mac, address: address) == nil)
        }
        precondition(MeshPreferences.manualInterface(mac: "ff:ff:ff:ff:ff:ff", address: "10.0.1.20/24") == nil)
        precondition(MeshPreferences.url(network: trust, owner: "2", device: "own") != mesh.scope)
        do {
            try MeshPreferences(port: 17582).save(id: "7", to: url)
            preconditionFailure()
        } catch DiscoveryIssue.invalid {}
        try MeshPreferences(port: 8765, manualLAN: adapter).save(id: "7", to: url)
        let prefs = MeshPreferences.load(url)
        precondition(prefs["5"] == nil && prefs["7"]?.manualLAN == adapter && prefs["7"]?.port == 8765)
        asleep.preferences = prefs["7"]!
        precondition(asleep.desktop.canWake)
        var localSent = false
        _ = try WakeOnLAN.wakeInterfaces(
            asleep.desktop.lan, onlinePeers: [], localDeviceName: "test",
            localLANs: [adapter],
            localSender: { address, dest in
                localSent = address == mac && dest == "192.168.1.255"
            })
        precondition(localSent)
        let baseURL = online.node!.url!
        let deviceId = UUID().uuidString.lowercased()
        let data = try JSONSerialization.data(
            withJSONObject: [
                "service": "tailremote", "name": "host-5", "deviceId": deviceId,
                "deviceType": "desktop", "lan": [adapter.dictionary], "viewing": true,
            ] as [String: Any])
        let response = HTTPURLResponse(url: baseURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let https = PeerDiscovery.parseOnlinePeer(
            data: data, response: response, node: online.node!,
            url: baseURL, cached: nil, latencyMs: 14)!
        online.applyHTTPS(https)
        let payload = mesh.payload([online.desktop, asleep.desktop])
        let row = payload.first(where: { $0["id"] as? String == "5" })!
        precondition(row["deviceId"] as? String == deviceId)
        precondition(payload.filter { $0["deviceId"] != nil }.count == 1)
        precondition(payload.count == 5 && row["latencyMs"] as? Int == 14 && row["viewing"] as? Bool == true)
        precondition(row["networkPath"] as? String == "relay:test" && row["url"] as? String == baseURL.absoluteString)
        precondition(payload.first(where: { $0["id"] as? String == "7" })?["url"] as? String == "")
        precondition(online.desktop.lan == [adapter] && !online.desktop.canWake)
        WakeOnLAN.cacheOnlinePeers([online.desktop], to: url)
        precondition(WakeOnLAN.loadCachedPeers(from: url)["5"]?.lan == [adapter])
        precondition(WakeOnLAN.loadCachedPeers(from: url)["5"]?.deviceId == deviceId)
        let legacy = DesktopPeer(id: online.id, name: online.name, available: true, url: baseURL, lan: [adapter])
        WakeOnLAN.cacheOnlinePeers([legacy], to: url)
        precondition(WakeOnLAN.loadCachedPeers(from: url)["5"]?.deviceId == deviceId)
        let moved = DesktopPeer(id: online.id, name: online.name, available: true,
                                url: URL(string: "https://moved.example.test:7443"), lan: [adapter])
        WakeOnLAN.cacheOnlinePeers([moved], to: url)
        precondition(WakeOnLAN.loadCachedPeers(from: url)["5"]?.deviceId == nil)
        online.preferences = prefs["7"]!
        online.service = .direct
        precondition(online.url?.port == 8765 && !online.matchesTarget(mesh.peers.first(where: { $0.id == "5" })!))
        precondition(MeshDiscovery.isPairingPage(Data("<html>TailRemote token".utf8)))
        precondition(!MeshDiscovery.isPairingPage(Data("<html>Proxy error".utf8)))
    }

    private static func checkUpdates() throws {
        let version = HeadscaleUpdates.version("2.5.0", build: "25003")!
        precondition(SemVer.isNewer(version, than: "2.5.0.25002"))
        precondition(!SemVer.isNewer("2.5.0.25001", than: "2.5.0.25002"))
        precondition(HeadscaleUpdates.version("2.5.0", build: "25003-beta") == nil)
        let path =
            "https://github.com/ihao/tailremote/releases/download/ahao-v\(version)/TailRemote-Headscale-macOS.zip"
        func release(_ url: String, digest: String = String(repeating: "a", count: 64)) -> UpdateRelease {
            UpdateRelease(version: version, notes: "", urls: [URL(string: url)!], sha256: digest)
        }
        precondition(HeadscaleUpdates.allows(release(path)))
        precondition(!HeadscaleUpdates.allows(release(path, digest: "bad")))
        precondition(!HeadscaleUpdates.allows(release(path.replacingOccurrences(of: "/ihao/", with: "/other/"))))
        precondition(!HeadscaleUpdates.allows(release(path.replacingOccurrences(of: "https:", with: "http:"))))
        if HeadscaleSecrets.production {
            precondition(AppUpdater.manifestURL == HeadscaleUpdates.manifest)
            precondition(InstalledAppBundle.expectedBundleIdentifier == HeadscaleSecrets.bundleID)
            let installed = InstalledAppBundle.resolve(executableURL: InstalledAppBundle.currentProcessExecutableURL())
            precondition(installed != nil && installed?.executableName == "TailRemoteHeadscale")
        }
    }

    private static func checkAccountSwitch(_ initial: [String: Any]) throws {
        let saved = HeadscaleNetwork(name: "control.example.test", suffix: "mesh.example.test")
        func snapshot(_ input: [String: Any]) throws -> Mesh {
            try MeshDiscovery.parse(
                JSONSerialization.data(withJSONObject: input), trusted: saved,
                control: "https://controlplane.tailscale.com")
        }
        let original = try snapshot(initial)
        var cloud = initial
        cloud["CurrentTailnet"] =
            [
                "Name": "personal.example", "MagicDNSSuffix": "tailabc.ts.net",
                "StableID": "test-cloud", "MagicDNSEnabled": true,
            ] as [String: Any]
        cloud["CertDomains"] = NSNull()
        var me = initial["Self"] as! [String: Any]
        me["DNSName"] = "self.tailabc.ts.net."
        cloud["Self"] = me
        let peer: [String: Any] = [
            "ID": "5", "HostName": "cloud-mac", "DNSName": "cloud-mac.tailabc.ts.net.",
            "UserID": 1, "TailscaleIPs": ["100.99.1.5"], "OS": "macOS", "Online": true,
        ]
        cloud["Peer"] = ["one": peer]
        let second = try snapshot(cloud)
        precondition(!second.nativeHTTPS && second.peers.count == 1 && second.peers[0].name == "cloud-mac")
        precondition(
            second.scope != original.scope && !second.peers[0].matchesTarget(original.peers.first { $0.id == "5" }!))
        precondition(second.hosted && second.trusted && second.peers[0].eligible)
        var certified = cloud
        certified["CertDomains"] = ["self.tailabc.ts.net"]
        let secure = try snapshot(certified)
        precondition(secure.nativeHTTPS && secure.peers[0].network.accepts(host: "cloud-mac.tailabc.ts.net"))
        let spoof = try MeshDiscovery.parse(
            JSONSerialization.data(withJSONObject: certified), trusted: saved,
            control: "https://controlplane.tailscale.com.evil.example")
        precondition(!spoof.trusted && !spoof.nativeHTTPS && !spoof.peers[0].eligible)
        var alternate = cloud
        alternate["CurrentTailnet"] = [
            "Name": "personal.example", "MagicDNSSuffix": "tailabc.ts.net", "StableID": "second",
        ]
        let separate = try snapshot(alternate)
        precondition(separate.scope != second.scope)
        let otherUser = try MeshDiscovery.parse(
            JSONSerialization.data(withJSONObject: alternate), trusted: nil,
            approved: [second.scope.lastPathComponent])
        precondition(!otherUser.trusted && !otherUser.peers[0].eligible)
        let profiles = try TSAccess.Account.decode(
            JSONSerialization.data(withJSONObject: [
                ["id": "ab01", "nickname": "Personal", "tailnet": "personal.example", "selected": true]
                    as [String: Any],
                ["id": "cd02", "account": "office", "tailnet": "control.example.test", "selected": false],
                ["id": "--list", "nickname": "invalid", "tailnet": "invalid", "selected": false],
            ]))
        precondition(profiles.count == 2 && profiles[0].selected && profiles[1].title == "office")
        cloud["Peer"] = NSNull()
        let onlySelf = try snapshot(cloud)
        precondition(onlySelf.peers.isEmpty && onlySelf.scope == second.scope)
        precondition(onlySelf.payload(original.peers.map(\.desktop)).isEmpty)
        for _ in 0..<10 {
            let a = try snapshot(initial)
            let b = try snapshot(certified)
            precondition(!a.hosted && a.trusted && b.hosted && b.peers.count == 1)
            precondition(b.payload(a.peers.map(\.desktop)).first?["name"] as? String == b.peers.first?.desktop.name)
        }
        let restored = try snapshot(initial)
        precondition(restored == original)
    }
}
