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

    private static var choosingAccount = false
    static func selectNetwork(then reload: @escaping @MainActor () -> Void) {
        guard !choosingAccount else { return }
        choosingAccount = true
        Task { @MainActor in
            defer { choosingAccount = false }
            let t = AppLanguage.shared
            let title = t.mesh("Tailscale 账号", "Tailscale accounts")
            let profiles = await Task.detached { (try? TSAccess.accounts()) ?? [] }.value
            let current = await Task.detached { try? MeshDiscovery.list() }.value
            guard current != nil || !profiles.isEmpty else {
                message(title, t.mesh("请先在 Tailscale 登录账号。", "Sign in to Tailscale first."))
                return
            }
            let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 322, height: 28), pullsDown: false)
            for account in profiles {
                let suffix = account.selected ? t.mesh("（当前）", " (current)") : ""
                let detail = account.title == account.tailnet ? "" : " · " + account.tailnet
                let title = account.title + detail + suffix
                // NSPopUpButton removes duplicates. Keep an explicit ID even for identical labels.
                var label = title
                var serial = 1
                while picker.item(withTitle: label) != nil {
                    serial += 1
                    label = title + " (\(serial))"
                }
                picker.addItem(withTitle: label)
                picker.lastItem?.representedObject = account.id
                if account.selected { picker.select(picker.lastItem) }
            }
            let prompt = NSAlert()
            prompt.messageText = title
            if !profiles.isEmpty { prompt.accessoryView = picker }
            var note = t.mesh(
                "自动跟随 Tailscale 当前账号。切换时 VPN 连接可能短暂中断。",
                "Follows Tailscale automatically. Switching can briefly interrupt VPN connections.")
            if let current {
                note = current.network.name + "  ·  " + current.network.suffix + "\n\n" + note
                if !current.trusted {
                    note += t.mesh(
                        "\n当前账号可查看设备。信任后才会检查同账号桌面服务，并在证书可用时启用 HTTPS。",
                        "\nView only. Trust this account to check your desktops and enable HTTPS when available.")
                }
            }
            prompt.informativeText = note
            let switchable = profiles.contains(where: { !$0.selected })
            prompt.addButton(withTitle: switchable ? t.mesh("切换账号", "Switch account") : "OK")
            prompt.addButton(withTitle: t.mesh("取消", "Cancel"))
            if current?.trusted == false {
                prompt.addButton(withTitle: t.mesh("信任当前账号", "Trust current account"))
            }
            let choice = prompt.runModal()
            if choice == .alertThirdButtonReturn, let current, !current.trusted {
                // Bind trust to the snapshot actually shown, never a newly selected profile.
                let live = await Task.detached { try? MeshDiscovery.list() }.value
                if current.scope == live?.scope { HeadscaleNetwork.remember(scope: current.scope) }
                reload()
                return
            }
            guard choice == .alertFirstButtonReturn, switchable,
                let id = picker.selectedItem?.representedObject as? String,
                let target = profiles.first(where: { $0.id == id })
            else { return }
            guard !target.selected else {
                reload()
                return
            }
            do { try await Task.detached { try TSAccess.switchAccount(target) }.value } catch {
                message(
                    title,
                    t.mesh(
                        "暂未确认切换完成，请在 Tailscale 中查看登录状态。",
                        "Switch not confirmed. Check the selected account in Tailscale."))
            }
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
