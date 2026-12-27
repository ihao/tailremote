// TailRemote · Headscale, client-side discovery for the macOS hub. AGPL-3.0.
import AppKit
import CFNetwork
import Security

enum MeshService: String, Sendable {
    case checking = "检查远控中"
    case direct = "配对页可达"
    case https = "HTTPS 可用"
    case offline = "VPN 离线"
    case visible = "仅显示设备"
    case timeout = "远控超时"
    case refused = "远控未启动"
    case proxy = "代理未绕过"
    case other = "远控未确认"
    var available: Bool { self == .direct || self == .https }
    var code: String { self == .direct ? "pairing-page" : String(describing: self) }
}
struct MeshEntry: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let os: String
    let online: Bool
    let ip: String
    let dns: String
    let sameOwner: Bool
    let network: HeadscaleNetwork
    let scope: URL
    let node: TSAccess.Node?
    let eligible: Bool
    var service: MeshService
    var preferences = MeshPreferences()
    var latencyMs: Int?
    var viewing = false
    var advertisedName: String?
    // TailRemote's advertised ID is metadata. The scoped Tailscale node remains the row identity.
    var deviceId: String?
    var deviceType: String?
    var lan: [LANInterface] = []

    var networkPath: String? { online ? node?.activeNetworkPath.map(MeshDiscovery.label) : nil }
    var port: Int { preferences.port }
    var directURL: URL? { URL(string: "http://\(ip):\(port)/") }
    func matchesTarget(_ other: Self) -> Bool {
        scope == other.scope && id == other.id && dns == other.dns && ip == other.ip
            && port == other.port && eligible && other.eligible
    }
    var url: URL? {
        switch service {
        case .direct: return directURL
        case .https: return node?.url
        default: return nil
        }
    }
    var icon: String {
        switch os.lowercased() {
        case "android", "ios": return "iphone"
        case "tvos": return "appletv"
        case "ipados": return "ipad"
        case "windows": return "pc"
        case "linux": return "server.rack"
        case "macos": return name.lowercased().contains("book") ? "laptopcomputer" : "desktopcomputer"
        default: return "network"
        }
    }
}
struct Mesh: Sendable, Equatable {
    var ip: String
    var name: String
    var nativeHTTPS: Bool
    let network: HeadscaleNetwork
    let hosted: Bool
    let trusted: Bool
    var peers: [MeshEntry]
    let scope: URL

    /// Keep the last result only until the same endpoint is probed again. Latency,
    /// routing and viewer data are probe results, not part of the endpoint identity.
    func rowsWhileProbing(previous: [DesktopPeer]) -> [DesktopPeer] {
        let cached = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        return peers.map { entry in
            guard trusted, entry.online, entry.service == .checking,
                  let row = cached[entry.id], let last = row.mesh, last.online,
                  entry.matchesTarget(last), entry.network == last.network,
                  entry.sameOwner, last.sameOwner, entry.os == last.os,
                  entry.preferences == last.preferences,
                  last.service != .https || (nativeHTTPS && entry.node?.url == row.url)
            else { return entry.desktop }
            return row
        }
    }

    func validRelays(_ candidates: [DesktopPeer]) -> [DesktopPeer] {
        guard nativeHTTPS else { return [] }
        return candidates.filter { row in
            guard let entry = row.mesh, entry.service == .https, let url = row.url,
                MeshDiscovery.directSystem(url)
            else { return false }
            return peers.contains { $0.online && $0.matchesTarget(entry) }
        }
    }

    func target(named query: String) -> DesktopPeer? {
        let matches = peers.filter {
            $0.eligible && !$0.online
                && [$0.id, $0.name, $0.desktop.name, $0.dns, $0.ip].contains(where: {
                    $0.caseInsensitiveCompare(query) == .orderedSame
                })
        }
        return matches.count == 1 ? matches.first?.desktop : nil
    }

    mutating func loadPreferences() {
        let preferences = MeshPreferences.load(scope)
        let cached = WakeOnLAN.loadCachedPeers(from: scope)
        let previous = SettingsStore.readDictionary(from: scope)["lastHosts"] as? [String: String] ?? [:]
        for i in peers.indices where peers[i].eligible {
            let id = peers[i].id
            peers[i].preferences = preferences[id] ?? MeshPreferences()
            peers[i].advertisedName = previous[id].map(MeshDiscovery.label)
            if let record = cached[id], record.dns == peers[i].dns {
                peers[i].lan = record.lan
                peers[i].advertisedName = record.hostName ?? peers[i].advertisedName
                peers[i].deviceId = record.deviceId
                peers[i].deviceType = record.deviceType
            }
        }
    }

    // Keep one row per visible member. Never synthesize an HTTPS URL for an unreachable host.
    func payload(_ enriched: [DesktopPeer]) -> [[String: Any]] {
        let known = Dictionary(uniqueKeysWithValues: enriched.map { ($0.id, $0) })
        let rows = peers.map { entry -> DesktopPeer in
            if let row = known[entry.id], let old = row.mesh,
                old.matchesTarget(entry), old.online == entry.online
            {
                return row
            }
            return entry.desktop
        }
        let original = PeerDiscovery.peersJSONPayload(peers: rows, nodes: peers.compactMap(\.node))
        return zip(rows, original).map { row, raw in
            guard let entry = row.mesh else { return raw }
            var data = raw
            data["ip"] = entry.ip
            data["dns"] = entry.dns
            data["os"] = entry.os
            data["online"] = entry.online
            data["service"] = entry.service.code
            data["url"] = row.url?.absoluteString ?? ""
            return data
        }
    }
}

enum DiscoveryIssue: String, LocalizedError {
    case connection = "请确认 Tailscale 已连接，然后刷新。"
    case other = "未授权当前网络，请核对网络设置。"
    case invalid = "Tailscale 没有返回完整的设备信息，请刷新。"
    var errorDescription: String? { rawValue }
}
final class MeshNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }
}
enum MeshDiscovery {
    static func vpnAddress(_ addresses: [String]) -> String? {
        addresses.first { a in
            let c = a.split(separator: ".").compactMap { UInt8($0) }
            return c.count == 4 && c[0] == 100 && (64...127).contains(c[1])
                && c.map { String($0) }.joined(separator: ".") == a
        }
    }
    static func label(_ value: String) -> String {
        let skip = CharacterSet.controlCharacters.union(
            CharacterSet(charactersIn: "\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"))
        return String(
            String(value.unicodeScalars.filter { !skip.contains($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(96))
    }
    static func list() throws -> Mesh {
        let data = try TSAccess.meshData()
        let network = try JSONObject.decode(data)["CurrentTailnet"] as? [String: Any]
        let control =
            (network?["MagicDNSSuffix"] as? String)?.lowercased().hasSuffix(".ts.net") == true
            ? TSAccess.controlURL() : nil
        var mesh = try parse(
            data, trusted: HeadscaleNetwork.bundled, legacy: HeadscaleNetwork.legacy,
            approved: HeadscaleNetwork.savedScopes, control: control)
        if mesh.trusted { mesh.loadPreferences() }
        return mesh
    }
    static func parse(
        _ data: Data, trusted: HeadscaleNetwork?, legacy: HeadscaleNetwork? = nil,
        approved: Set<String> = [], control: String? = nil
    ) throws -> Mesh {
        let json = try JSONObject.decode(data)
        guard JSONObject.bool(json, "TUN") != false, json["BackendState"] as? String == "Running",
            let own = json["Self"] as? [String: Any], JSONObject.bool(own, "Online") == true,
            let ip = vpnAddress(own["TailscaleIPs"] as? [String] ?? []),
            let me = own["ID"] as? String, let uid = own["UserID"] as? NSNumber
        else { throw DiscoveryIssue.connection }
        guard !me.isEmpty, let tailnet = json["CurrentTailnet"] as? [String: Any],
            let network = HeadscaleNetwork(tailnet)
        else { throw DiscoveryIssue.invalid }
        let scope = MeshPreferences.url(
            network: network, owner: uid.stringValue, device: me,
            stableID: tailnet["StableID"] as? String)
        let hosted = network.isHosted(control: control)
        // Every connected account may show its own inventory. Active traffic is narrower.
        let allowed = hosted || network == trusted || network == legacy || approved.contains(scope.lastPathComponent)
        let native =
            allowed
            && (try? TSAccess.validateStatus(data: data)).map {
                network.accepts(host: $0.host.lowercased())
            } == true
        let all = json["Peer"] as? [String: Any] ?? [:]
        var peers = [MeshEntry]()
        for (_, v) in all {
            guard let dict = v as? [String: Any], let id = dict["ID"] as? String, !id.isEmpty else {
                throw DiscoveryIssue.invalid
            }
            if id == me { continue }
            let parsed = TSAccess.Node(dictionary: dict)
            let ips = parsed?.TailscaleIPs ?? dict["TailscaleIPs"] as? [String] ?? []
            let ip4 = vpnAddress(ips)
            let displayIP = ip4 ?? label(ips.first ?? "")
            let dns = (parsed?.DNSName ?? dict["DNSName"] as? String ?? "").lowercased().trimmingCharacters(
                in: CharacterSet(charactersIn: "."))
            let os = label(parsed?.OS ?? dict["OS"] as? String ?? "设备")
            let host = label(parsed?.HostName ?? dict["HostName"] as? String ?? "")
            let name = [host, label(String(dns.split(separator: ".").first ?? "")), displayIP, os, "设备"].first {
                !$0.isEmpty
            }!
            let online = parsed?.Online ?? JSONObject.bool(dict, "Online") ?? false
            let same =
                uid == (dict["UserID"] as? NSNumber) && uid.uint64Value != 0
                && (dict["Tags"] as? [String] ?? []).isEmpty
            let testable =
                allowed && same && ip4 != nil && ["macos", "windows", "linux"].contains(os.lowercased()) && ip4 != ip
            peers.append(
                MeshEntry(
                    id: id, name: name, os: os.lowercased() == "windows" ? "Windows" : os,
                    online: online, ip: displayIP, dns: dns, sameOwner: same, network: network,
                    scope: scope, node: parsed, eligible: testable,
                    service: !online ? .offline : (testable ? .checking : .visible)))
        }
        guard Set(peers.map(\.id)).count == peers.count else { throw DiscoveryIssue.invalid }
        peers.sort { a, b in
            if a.online != b.online { return a.online }
            if a.os != b.os { return a.os.localizedCaseInsensitiveCompare(b.os) == .orderedAscending }
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
        let selfName = label(own["HostName"] as? String ?? "这台 Mac")
        return Mesh(
            ip: ip, name: selfName, nativeHTTPS: native, network: network, hosted: hosted, trusted: allowed,
            peers: peers, scope: scope)
    }
    static func directSystem(_ url: URL) -> Bool {
        guard let setup = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
            let arr = CFNetworkCopyProxiesForURL(url as CFURL, setup).takeRetainedValue() as? [[String: Any]],
            let kind = arr.first?[kCFProxyTypeKey as String] as? String
        else { return false }
        return kind == kCFProxyTypeNone as String
    }
    static func revalidate(_ item: MeshEntry) async -> URL? {
        guard let url = item.url, let state = try? await Task.detached(operation: { try list() }).value,
            let live = state.peers.first(where: { $0.matchesTarget(item) }),
            live.online, live.service == .checking,
            await check(live, native: state.nativeHTTPS).service == item.service,
            directSystem(url)
        else { return nil }
        return url
    }

    static func check(_ peer: MeshEntry, native: Bool) async -> MeshEntry {
        guard peer.service == .checking, peer.eligible, peer.sameOwner, peer.online,
            vpnAddress([peer.ip]) != nil, !Task.isCancelled
        else { return peer }
        var result = peer
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 4
        let session = URLSession(configuration: config, delegate: MeshNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        func elapsed(_ start: UInt64) -> Int {
            Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }

        if native, let node = peer.node, let base = node.url, base.host == peer.dns,
            peer.network.accepts(host: peer.dns), directSystem(base)
        {
            let start = DispatchTime.now().uptimeNanoseconds
            if let (data, response) = try? await session.data(from: base.appendingPathComponent("api/device")),
                let parsed = PeerDiscovery.parseOnlinePeer(
                    data: data, response: response, node: node,
                    url: base, cached: nil, latencyMs: elapsed(start))
            {
                result.applyHTTPS(parsed)
                return result
            }
        }

        guard !Task.isCancelled, let url = peer.directURL, directSystem(url) else {
            result.service = .proxy
            return result
        }
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            let (data, response) = try await session.data(from: url)
            if (response as? HTTPURLResponse)?.statusCode == 200, isPairingPage(data) {
                result.service = .direct
                result.latencyMs = elapsed(start)
            } else {
                result.service = .other
            }
        } catch let err as URLError {
            switch err.code {
            case .timedOut: result.service = .timeout
            case .cannotConnectToHost: result.service = .refused
            default: result.service = .other
            }
        } catch { result.service = .other }
        return result
    }

    static func isPairingPage(_ data: Data) -> Bool {
        let body = String(decoding: data.prefix(65536), as: UTF8.self).lowercased()
        return body.contains("<html") && body.contains("tailremote") && body.contains("token")
    }
}

extension MeshEntry {
    mutating func applyHTTPS(_ parsed: DesktopPeer) {
        guard parsed.id == id, eligible, online, parsed.url?.scheme == "https",
            parsed.url?.host == dns
        else { return }
        service = .https
        advertisedName = parsed.hostName.map(MeshDiscovery.label)
        deviceId = parsed.deviceId ?? deviceId
        deviceType = parsed.deviceType
        latencyMs = parsed.latencyMs
        viewing = parsed.viewing
        if !parsed.lan.isEmpty { lan = parsed.lan }
    }

    func rememberHost() {
        try? SettingsStore.update(at: scope) { state in
            var hosts = state["lastHosts"] as? [String: String] ?? [:]
            hosts[id] = advertisedName ?? name
            state["lastHosts"] = hosts
        }
    }

    var desktop: DesktopPeer {
        let displayName = PeerDiscovery.resolvePeerDisplayName(
            hostName: advertisedName ?? name, dnsName: dns, tailscaleHostName: node?.HostName)
        var row = DesktopPeer(
            id: id, deviceId: deviceId, name: displayName.isEmpty ? name : MeshDiscovery.label(displayName),
            hostName: advertisedName ?? name, available: service.available,
            latencyMs: latencyMs, networkPath: networkPath, viewing: viewing, deviceType: deviceType ?? icon, url: url,
            lan: preferences.manualLAN.map { [$0] } ?? lan, lastSeen: PeerDiscovery.parseRFC3339(node?.LastSeen))
        row.mesh = self
        return row
    }
}

extension MeshDiscovery {
    // Limit concurrent requests. Non-desktop, tagged and other users' peers are display-only.
    @MainActor static func probe(_ mesh: Mesh, persist: Bool = true, apply: @MainActor (MeshEntry) -> Void) async {
        var cache: [DesktopPeer] = []
        await withTaskGroup(of: MeshEntry.self) { group in
            var items = mesh.peers.filter { $0.service == .checking }.makeIterator()
            func checked(_ node: MeshEntry) async -> MeshEntry {
                await check(node, native: mesh.nativeHTTPS)
            }
            for _ in 0..<6 {
                if let item = items.next() { group.addTask { await checked(item) } }
            }
            for await entry in group {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if entry.service == .https && !entry.lan.isEmpty && entry.preferences.manualLAN == nil {
                    cache.append(entry.desktop)
                }
                apply(entry)
                if let item = items.next() { group.addTask { await checked(item) } }
            }
        }
        if persist && !Task.isCancelled && !cache.isEmpty { WakeOnLAN.cacheOnlinePeers(cache, to: mesh.scope) }
    }
}
