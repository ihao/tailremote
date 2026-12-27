import AppKit

/// One clock for the hub and the menu-only host. Each tick uses the current window state.
@MainActor
final class PeerRefreshSchedule {
    static let defaultSeconds = 30
    static let range = 5...3600
    private static let key = "DeviceRefreshIntervalSeconds"
    private let defaults: UserDefaults
    private var onTick: (@MainActor () -> Void)?
    private(set) var timer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func parse(_ text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.allSatisfy({ $0.isASCII && $0.isNumber }),
              let seconds = Int(value), range.contains(seconds) else { return nil }
        return seconds
    }

    var seconds: Int {
        let value = defaults.integer(forKey: Self.key)
        return Self.range.contains(value) ? value : Self.defaultSeconds
    }

    func start(_ action: @escaping @MainActor () -> Void) {
        stop()
        onTick = action
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(seconds), repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.timer === timer else { timer.invalidate(); return }
                self.onTick?()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        onTick = nil
    }

    func save(_ value: Int) {
        guard Self.range.contains(value), value != seconds else { return }
        defaults.set(value, forKey: Self.key)
        if let onTick { start(onTick) }
    }
}

@MainActor
final class PeerRefreshSettings: NSObject, NSTextFieldDelegate {
    static var menuTitle: String { AppLanguage.shared.mesh("设置…", "Settings…") }
    private let alert = NSAlert()
    private let field = NSTextField()
    private let hint = NSTextField(labelWithString: "")
    private let schedule: PeerRefreshSchedule

    init(schedule: PeerRefreshSchedule) {
        self.schedule = schedule
        super.init()
        let language = AppLanguage.shared
        alert.messageText = language.mesh("设置", "Settings")
        alert.informativeText = language.mesh(
            "自动刷新「我的设备」。也可随时按 ⌘R 手动刷新。",
            "Refresh My Devices automatically. Press ⌘R to refresh at any time.")
        alert.addButton(withTitle: language.mesh("保存", "Save"))
        alert.addButton(withTitle: language.mesh("取消", "Cancel")).keyEquivalent = "\u{1b}"
        let title = language.mesh("刷新间隔", "Refresh interval")
        let label = NSTextField(labelWithString: title)
        field.setAccessibilityLabel(title)
        field.alignment = .right
        field.stringValue = String(schedule.seconds)
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: 68).isActive = true
        let unit = NSTextField(labelWithString: language.mesh("秒", "seconds"))
        let reset = NSButton(title: language.mesh("恢复默认", "Reset to default"),
                             target: self, action: #selector(resetInterval))
        let row = NSStackView(views: [label, field, unit, reset])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let content = NSStackView(views: [row, hint])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 6
        validate()
        content.setFrameSize(content.fittingSize)
        alert.accessoryView = content
        alert.window.initialFirstResponder = field
    }

    func controlTextDidChange(_ notification: Notification) { validate() }

    @objc private func resetInterval() {
        field.stringValue = String(PeerRefreshSchedule.defaultSeconds)
        validate()
        field.selectText(nil)
    }

    private func validate() {
        let valid = PeerRefreshSchedule.parse(field.stringValue) != nil
        alert.buttons[0].isEnabled = valid
        hint.textColor = valid ? .secondaryLabelColor : .systemRed
        let range = PeerRefreshSchedule.range
        let initial = PeerRefreshSchedule.defaultSeconds
        hint.stringValue = AppLanguage.shared.mesh(
            "请输入 \(range.lowerBound)–\(range.upperBound) 之间的整数，默认 \(initial) 秒。",
            "Use whole seconds from \(range.lowerBound) to \(range.upperBound). Default: \(initial) seconds.")
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn,
              let seconds = PeerRefreshSchedule.parse(field.stringValue) else { return }
        schedule.save(seconds)
    }
}
