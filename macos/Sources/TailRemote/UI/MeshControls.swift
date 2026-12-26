import AppKit

extension AppLanguage {
    // Shared strings keep using the upstream localization tables.
    func mesh(_ chinese: String, _ english: String) -> String {
        resolvedCode.hasPrefix("zh") ? chinese : english
    }
}

extension MeshService {
    @MainActor var title: String {
        if AppLanguage.shared.resolvedCode.hasPrefix("zh") { return rawValue }
        switch self {
        case .checking: return "Checking host"
        case .direct: return "Pairing page reachable"
        case .https: return "HTTPS available"
        case .offline: return "VPN offline"
        case .visible: return "Display only"
        case .timeout: return "Host timeout"
        case .refused: return "Connection refused"
        case .proxy: return "Proxy detected"
        case .other: return "Host unconfirmed"
        }
    }
}

extension MeshEntry {
    @MainActor func routeLabel(_ language: AppLanguage) -> String {
        switch networkPath {
        case "direct": return "P2P"
        case "peer-relay": return language.mesh("节点中继", "Peer relay")
        case let path? where path.hasPrefix("relay:"): return "DERP · " + String(path.dropFirst(6))
        default: return language.mesh("路径未知", "Path unknown")
        }
    }

    @MainActor func status(_ language: AppLanguage, viewing: Bool) -> (String, String) {
        var details = [os, ip]
        if online {
            details.append(language.mesh("VPN 在线", "VPN online"))
            details.append(viewing ? language.t("devices.connected") : service.title)
        } else {
            details.append(service.title)
            if let last = PeerDiscovery.parseRFC3339(node?.LastSeen) {
                details.append(language.mesh("上次在线 ", "Last online ") + language.relativeTime(from: last))
            }
        }
        var network = [String]()
        if online && eligible {
            network.append(routeLabel(language))
            if let ms = latencyMs { network.append(language.mesh("服务响应 ", "Response ") + "\(ms) ms") }
            if service == .direct || port != 7444 { network.append("TCP \(port)") }
        }
        return (details.filter { !$0.isEmpty }.joined(separator: "  ·  "), network.joined(separator: "  ·  "))
    }
}

@MainActor
enum MeshControls {
    static func message(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    static func selectNetwork(then reload: @escaping @MainActor () -> Void) {
        Task {
            let t = AppLanguage.shared
            let title = t.mesh("信任当前网络", "Trust current network")
            let selection = await Task.detached { () -> HeadscaleNetwork? in
                guard let data = try? TSAccess.meshData(), let dict = try? JSONObject.decode(data),
                    let network = HeadscaleNetwork(dict["CurrentTailnet"] as? [String: Any]),
                    (try? MeshDiscovery.parse(data, trusted: network)) != nil
                else { return nil }
                return network
            }.value
            guard let selection else {
                message(
                    title, t.mesh("请先连接 Tailscale 并检查网络名称和 DNS 后缀。", "Check Tailscale, network name and DNS suffix."))
                return
            }
            let prompt = NSAlert()
            prompt.messageText = title
            prompt.informativeText =
                "\(selection.name)\n\(selection.suffix)\n\n"
                + t.mesh(
                    "将替换此前信任的网络。只在此网络内检查同账号且未打标签的桌面远控服务。配对仍然必需。",
                    "Replace the trusted network. Only untagged desktops belonging to your account will be checked. Pairing still applies."
                )
            prompt.addButton(withTitle: t.mesh("信任", "Trust"))
            prompt.addButton(withTitle: t.mesh("取消", "Cancel"))
            guard prompt.runModal() == .alertFirstButtonReturn else { return }
            UserDefaults.standard.set(
                ["Name": selection.name, "MagicDNSSuffix": selection.suffix], forKey: "TrustedTailnet")
            reload()
        }
    }

    static func configure(_ peer: DesktopPeer, then reload: @escaping () -> Void) {
        guard let node = peer.mesh, node.eligible else { return }
        let t = AppLanguage.shared
        let alert = NSAlert()
        alert.messageText = peer.name
        alert.informativeText =
            node.ip + "\n"
            + t.mesh(
                "为这台设备指定配对端口。没有 HTTPS 时可手动填写可信局域网网卡来启用离线唤醒。两项留空则使用自动发现。唤醒需要同网段发送端或可用的 HTTPS 中继。",
                "Set the pairing port. Optionally enter a trusted LAN adapter for wake without HTTPS. Leave both adapter fields blank for discovery. Wake requires a local subnet match or an HTTPS relay."
            )
        let fields = NSStackView()
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = 6
        func field(_ label: String, _ initial: String, _ hint: String) -> NSTextField {
            fields.addArrangedSubview(NSTextField(labelWithString: label))
            let input = NSTextField(string: initial)
            input.placeholderString = hint
            input.widthAnchor.constraint(equalToConstant: 290).isActive = true
            fields.addArrangedSubview(input)
            return input
        }
        let port = field(t.mesh("配对端口", "Pairing port"), String(node.port), "7444")
        let mac = field(t.mesh("网卡 MAC 地址", "MAC address"), node.preferences.manualLAN?.mac ?? "", "02:11:22:33:44:55")
        let cidr = field(
            t.mesh("局域网 IPv4 和前缀", "LAN IPv4 and prefix"), node.preferences.manualLAN?.hostCIDR ?? "", "192.168.1.20/24"
        )
        fields.frame.size = fields.fittingSize
        alert.accessoryView = fields
        alert.window.initialFirstResponder = port
        alert.addButton(withTitle: t.mesh("保存", "Save"))
        alert.addButton(withTitle: t.mesh("取消", "Cancel"))
        while alert.runModal() == .alertFirstButtonReturn {
            let addr = cidr.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = mac.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let manual = MeshPreferences.manualInterface(mac: raw, address: addr)
            guard let number = Int(port.stringValue), DirectNetworkConfig.isValidPort(number),
                (raw.isEmpty && addr.isEmpty) || manual != nil
            else {
                message(
                    t.mesh("设置无效", "Invalid settings"),
                    t.mesh(
                        "端口范围 1024–65535，排除 7443、17581、17582。网卡需要有效单播 MAC 和私有 IPv4/前缀。",
                        "Use ports 1024–65535 except 7443, 17581 and 17582. Use a unicast MAC with private IPv4/prefix."
                    ))
                continue
            }
            do {
                try MeshPreferences(port: number, manualLAN: manual).save(id: node.id, to: node.scope)
                reload()
            } catch { message(peer.name, error.localizedDescription) }
            return
        }
    }
}
