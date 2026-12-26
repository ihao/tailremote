// TailRemote · Headscale, client-side discovery for the macOS hub. AGPL-3.0.
import AppKit
import CFNetwork
import Security

enum MeshService: String, Sendable {
    case checking = "检查远控中", direct = "直连可用", https = "HTTPS 可用"
    case offline = "VPN 离线", visible = "仅显示设备", timeout = "远控超时"
    case refused = "远控未启动", proxy = "代理未绕过", other = "远控未确认"
    var available: Bool { self == .direct || self == .https }
}
struct MeshEntry: Identifiable, Equatable, Sendable {
    let id:String
    let name:String
    let os:String
    let online:Bool
    let ip:String
    let dns:String
    let sameOwner:Bool
    var service:MeshService
    var url:URL? {
        switch service {
        case .direct: return URL(string:"http://\(ip):7444/")
        case .https: return URL(string:"https://\(dns):7443/")
        default: return nil
        }
    }
    var icon:String {
        switch os.lowercased() {
        case "android","ios":return "iphone"
        case "tvos":return "appletv"
        case "ipados":return "ipad"
        case "windows":return "pc"
        case "linux":return "server.rack"
        case "macos":return name.lowercased().contains("book") ? "laptopcomputer" : "desktopcomputer"
        default:return "network"
        }
    }
}
struct Mesh: Sendable, Equatable {
    var ip:String
    var name:String
    var nativeHTTPS:Bool
    var peers:[MeshEntry]
}

enum DiscoveryIssue:String,LocalizedError {
    case connection="请确认 Tailscale 已连接，然后刷新。"
    case other="未授权当前网络，请核对网络设置。"
    case invalid="Tailscale 没有返回完整的设备信息，请刷新。"
    var errorDescription:String? {rawValue}
}
final class MeshNoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {completionHandler(nil)}
}
enum MeshDiscovery {
    static func vpnAddress(_ addresses:[String]) -> String? {
        addresses.first { a in
            let c=a.split(separator:".").compactMap{UInt8($0)}
            return c.count==4 && c[0]==100 && (64...127).contains(c[1]) && c.map{String($0)}.joined(separator:".")==a
        }
    }
    static func label(_ value:String) -> String {
        let skip=CharacterSet.controlCharacters.union(CharacterSet(charactersIn:"\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"))
        return String(String(value.unicodeScalars.filter{ !skip.contains($0) }).trimmingCharacters(in:.whitespacesAndNewlines).prefix(96))
    }
    static func list() throws -> Mesh {
        return try parse(TSAccess.meshData())
    }
    static func parse(_ data:Data, trusted: HeadscaleNetwork? = .configured) throws -> Mesh {
        let json=try JSONObject.decode(data)
        guard JSONObject.bool(json,"TUN") != false, json["BackendState"] as? String=="Running",
              let own=json["Self"] as? [String:Any],JSONObject.bool(own,"Online")==true,
              let ip=vpnAddress(own["TailscaleIPs"] as? [String] ?? []),
              let me=own["ID"] as? String,let uid=own["UserID"] as? NSNumber else{throw DiscoveryIssue.connection}
        guard let trusted, HeadscaleNetwork(json["CurrentTailnet"] as? [String:Any]) == trusted else { throw DiscoveryIssue.other }
        // Host HTTPS readiness is independent from membership in the peer list.
        let native=(try? TSAccess.validateStatus(data:data)) != nil
        let all=json["Peer"] as? [String:Any] ?? [:]
        var peers=[MeshEntry]()
        for (_,v) in all {
            guard let dict=v as? [String:Any],let id=dict["ID"] as? String,!id.isEmpty else{throw DiscoveryIssue.invalid}
            if id==me{continue}
            let parsed=TSAccess.Node(dictionary:dict)
            let ips=parsed?.TailscaleIPs ?? dict["TailscaleIPs"] as? [String] ?? []
            let ip4=vpnAddress(ips)
            let displayIP=ip4 ?? label(ips.first ?? "")
            let dns=(parsed?.DNSName ?? dict["DNSName"] as? String ?? "").lowercased().trimmingCharacters(in:CharacterSet(charactersIn:"."))
            let os=label(parsed?.OS ?? dict["OS"] as? String ?? "设备")
            let host=label(parsed?.HostName ?? dict["HostName"] as? String ?? "")
            let name=[host,label(String(dns.split(separator:".").first ?? "")),displayIP,os,"设备"].first{!$0.isEmpty}!
            let online=parsed?.Online ?? JSONObject.bool(dict,"Online") ?? false
            let same=uid == (dict["UserID"] as? NSNumber) && uid.uint64Value != 0 && (dict["Tags"] as? [String] ?? []).isEmpty
            let testable=same && ip4 != nil && ["macos","windows","linux"].contains(os.lowercased()) && ip4 != ip
            peers.append(MeshEntry(id:id,name:name,os:os.lowercased()=="windows" ? "Windows":os,
                        online:online,ip:displayIP,dns:dns,sameOwner:same,
                        service:!online ? .offline : (testable ? .checking:.visible)))
        }
        guard Set(peers.map(\.id)).count==peers.count else{throw DiscoveryIssue.invalid}
        peers.sort { a,b in
            if a.online != b.online {return a.online}
            if a.os != b.os {return a.os.localizedCaseInsensitiveCompare(b.os) == .orderedAscending}
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        let selfName=label(own["HostName"] as? String ?? "这台 Mac")
        return Mesh(ip:ip,name:selfName,nativeHTTPS:native,peers:peers)
    }
    static func directSystem(_ url:URL) -> Bool {
        guard let setup=CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
              let arr=CFNetworkCopyProxiesForURL(url as CFURL,setup).takeRetainedValue() as? [[String:Any]],
              let kind=arr.first?[kCFProxyTypeKey as String] as? String else{return false}
        return kind == kCFProxyTypeNone as String
    }
    static func revalidate(_ item: MeshEntry) async -> URL? {
        guard let url = item.url, let state = try? list(),
              let live = state.peers.first(where: { $0.id == item.id && $0.ip == item.ip && $0.dns == item.dns }),
              live.sameOwner, live.online, live.service == .checking,
              await check(live,native:state.nativeHTTPS) == item.service, directSystem(url) else {return nil}
        return url
    }
    static func check(_ peer: MeshEntry, native:Bool) async -> MeshService {
        guard peer.service == .checking,peer.sameOwner,peer.online,vpnAddress([peer.ip]) != nil else{return peer.service}
        let config=URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary=[:]
        config.httpShouldSetCookies=false
        config.urlCache=nil
        config.httpCookieStorage=nil
        config.urlCredentialStorage=nil
        config.timeoutIntervalForRequest=3
        config.timeoutIntervalForResource=4
        let session=URLSession(configuration:config,delegate:MeshNoRedirect(),delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        if native,HeadscaleNetwork.configured?.accepts(host: peer.dns) == true,
           let api=URL(string:"https://\(peer.dns):7443/api/device"),directSystem(api),
           let (data,res)=try? await session.data(from:api),(res as? HTTPURLResponse)?.statusCode==200,
           let dict=try? JSONObject.decode(data),dict["service"] as? String=="tailremote" {return .https}
        guard let url=URL(string:"http://\(peer.ip):7444/"),directSystem(url) else{return .proxy}
        do{
            let (data,res)=try await session.data(from:url)
            guard (res as? HTTPURLResponse)?.statusCode==200 else{return .other}
            let body=String(decoding:data.prefix(65536),as:UTF8.self).lowercased()
            return body.contains("<html") && body.contains("tailremote") && body.contains("token") ? .direct : .other
        }catch let err as URLError{
            if err.code == .timedOut{return .timeout}
            if err.code == .cannotConnectToHost{return .refused}
            return .other
        }catch{return .other}
    }
}

extension MeshEntry {
    var desktop: DesktopPeer {
        var row = DesktopPeer(id:id, name:name, hostName:dns, available:service.available, deviceType:icon, url:url)
        row.mesh = self
        return row
    }
}

extension MeshDiscovery {
    // Limit concurrent requests. Non-desktop, tagged and other users' peers are display-only.
    @MainActor static func probe(_ mesh: Mesh, apply: @MainActor (MeshEntry) -> Void) async {
        await withTaskGroup(of:MeshEntry.self) { group in
            var items = mesh.peers.filter{$0.service == .checking}.makeIterator()
            func checked(_ node:MeshEntry) async -> MeshEntry {
                var result = node
                result.service = await check(node,native:mesh.nativeHTTPS)
                return result
            }
            for _ in 0..<6 {
                if let item=items.next() {group.addTask {await checked(item)}}
            }
            for await entry in group {
                apply(entry)
                if let item=items.next() {group.addTask {await checked(item)}}
            }
        }
    }
}
