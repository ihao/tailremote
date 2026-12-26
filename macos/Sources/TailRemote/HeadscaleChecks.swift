import Foundation
enum HeadscaleChecks {
    static func run() throws {
        let me:[String:Any]=["ID":"own","HostName":"Self","OS":"macOS","TailscaleIPs":["100.99.1.3"],"UserID":1,"Online":true,"DNSName":"self.mesh.example.test."]
        func node(_ i:Int,_ os:String,_ online:Bool,_ owner:Int=1) -> [String:Any] {
            ["ID":String(i),"HostName":"host-\(i)","UserID":owner,"OS":os,"TailscaleIPs":["100.99.1.\(i)"],"Online":online,"DNSName":"host-\(i).mesh.example.test."]
        }
        var n:[String:Any]=["BackendState":"Running","TUN":true,"Self":me,"CertDomains":NSNull(),"CurrentTailnet":["Name":"control.example.test","MagicDNSSuffix":"mesh.example.test"],
        "Peer":["p1":node(5,"windows",true),"p2":node(6,"iOS",true),"p3":node(7,"macOS",false),"p4":node(8,"linux",true,2),"p5":node(9,"other",true)]]
        func read() throws -> Mesh {try MeshDiscovery.parse(JSONSerialization.data(withJSONObject:n), trusted: HeadscaleNetwork(name:"control.example.test",suffix:"mesh.example.test"))}
        let first=try read()
        precondition(!first.nativeHTTPS && first.peers.count==5 && first.peers.filter(\.online).count==4)
        precondition(first.peers.filter{$0.service == .checking}.count==1)
        precondition(first.peers.filter{$0.service == .visible}.count==3)
        precondition(first.peers.allSatisfy{$0.url==nil})
        n["CertDomains"]=["self.mesh.example.test"]
        let second=try read();precondition(second.nativeHTTPS && second.peers==first.peers)
        n["CurrentTailnet"]=["Name":"example.org","MagicDNSSuffix":"mesh.example.test"]
        do {_=try read();preconditionFailure()} catch DiscoveryIssue.other{}
        precondition(MeshDiscovery.vpnAddress(["127.0.0.1","100.64.99.256","100.128.1.3","100.64.1.0/path"]) == nil)
        precondition(MeshDiscovery.vpnAddress(["::1","100.99.1.5"])=="100.99.1.5")
        let code = DirectNetworkConfig.generateToken()
        precondition(DirectNetworkConfig.isShortToken(code))
        precondition(DirectNetworkConfig.tokenMatches(code.lowercased(),expected:code))
        precondition(!DirectNetworkConfig.tokenMatches("?",expected:code))
        precondition(DirectNetwork.qrURL(ip:"100.99.1.3",port:7444,token:code).hasPrefix("HTTP://100.99.1.3:7444/T/"))
        precondition(DirectNetwork.isPrivatePeer("100.99.1.3") && DirectNetwork.isPrivatePeer("192.168.1.2"))
        precondition(!DirectNetwork.isPrivatePeer("8.8.8.8") && !DirectNetwork.isPrivatePeer("100.128.0.1"))
        precondition(TSAccess.localPort == 17582 && !DirectNetworkConfig.isValidPort(17582))
        precondition(!DirectNetworkConfig.isValidPort(7443) && DirectNetworkConfig.isValidPort(7444))
        precondition(LocalKeyStore.isValidKey(LocalKeyStore.generateKey()))
        precondition(DirectNetworkConfig(dictionary:DirectNetworkConfig(enabled:true,token:code).dictionary)?.token == code)
        n["CurrentTailnet"]=["Name":"control.example.test","MagicDNSSuffix":"mesh.example.test"]
        n["TUN"]=false
        do {_=try read();preconditionFailure()} catch DiscoveryIssue.connection{}
    }
}
