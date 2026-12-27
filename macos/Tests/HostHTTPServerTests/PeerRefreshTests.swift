import AppKit
import XCTest
@testable import TailRemote

final class PeerRefreshTests: XCTestCase {
    @MainActor
    func testIntervalValidation() {
        for text in ["", " ", "0", "-5", "+8", "4", "3601", "12.5", "30s", "1e2", "9999999999999999999999"] {
            XCTAssertEqual(PeerRefreshSchedule.parse(text), nil)
        }
        XCTAssertEqual(PeerRefreshSchedule.parse("5"), 5)
        XCTAssertEqual(PeerRefreshSchedule.parse(" 45 "), 45)
        XCTAssertEqual(PeerRefreshSchedule.parse("3600"), 3600)
    }

    @MainActor
    func testOneLiveTimerAndPersistentInterval() {
        let domain = "test.peer-refresh." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let schedule = PeerRefreshSchedule(defaults: defaults)
        var ticks = 0
        schedule.start { ticks += 1 }
        defer { schedule.stop() }
        let first = schedule.timer!
        XCTAssertEqual(first.timeInterval, 30)
        schedule.save(0)
        XCTAssertTrue(first.isValid)
        schedule.save(47)
        XCTAssertFalse(first.isValid)
        let second = schedule.timer!
        XCTAssertEqual(second.timeInterval, 47)
        XCTAssertEqual(PeerRefreshSchedule(defaults: UserDefaults(suiteName: domain)!).seconds, 47)
        schedule.save(47)
        XCTAssertTrue(schedule.timer === second)
        second.fire()
        XCTAssertEqual(ticks, 1)
        schedule.save(PeerRefreshSchedule.defaultSeconds)
        XCTAssertFalse(second.isValid)
        XCTAssertEqual(schedule.timer?.timeInterval, 30)
        schedule.stop()
        XCTAssertTrue(schedule.timer == nil)
    }

    private func fixture(scope: URL, online: Bool = true, trusted: Bool = true, ip: String = "100.99.1.5") -> Mesh {
        let network = HeadscaleNetwork(name: "control.example.test", suffix: "mesh.example.test")!
        let entry = MeshEntry(
            id: "5", name: "desktop", os: "macOS", online: online, ip: ip, dns: "desktop.mesh.example.test",
            sameOwner: true, network: network, scope: scope, node: nil, eligible: trusted,
            service: !online ? .offline : (trusted ? .checking : .visible))
        return Mesh(ip: "100.99.1.3", name: "local", nativeHTTPS: false, network: network,
                    hosted: false, trusted: trusted, peers: [entry], scope: scope)
    }

    func testInvalidationBeforeProbes() {
        let scope = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let active = fixture(scope: scope)
        var last = active.peers[0]
        last.service = .direct
        last.latencyMs = 17
        var movedPort = active
        movedPort.peers[0].preferences = MeshPreferences(port: 8765)
        var removed = active
        removed.peers = []
        for changed in [fixture(scope: scope.appendingPathComponent("other")), fixture(scope: scope, online: false),
                        fixture(scope: scope, trusted: false), fixture(scope: scope, ip: "100.99.1.8"), movedPort, removed] {
            XCTAssertEqual(changed.rowsWhileProbing(previous: [last.desktop]), changed.peers.map(\.desktop))
        }
        last.service = .https
        XCTAssertEqual(active.rowsWhileProbing(previous: [last.desktop]), active.peers.map(\.desktop))
    }

    @MainActor
    func testRefreshPreservesReachabilityWhileCheckingSameTarget() async {
        let host = HostController()
        let snapshot = fixture(scope: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        host.mesh = snapshot
        var result = snapshot.peers[0]
        result.service = .direct
        result.latencyMs = 17
        var renders: [HubState] = []
        var updates = 0
        let model = HubViewModel(
            host: host, updater: AppUpdater(now: { .distantPast }),
            initialStatus: .init(screenRecording: false, launchAtLogin: false),
            probeMesh: { _, apply in apply(result) },
            onSyncTailnet: { done in done() }, onOpenPeer: { _ in },
            onPeersUpdated: { _ in updates += 1 }, readRecent: { [:] })
        model.peers = [result.desktop]
        updates = 0
        model.onChange = { renders.append($0) }
        for background in [true, false] {
            await withCheckedContinuation { cont in
                model.refreshPeers(background: background) { cont.resume() }
            }
        }
        XCTAssertTrue(renders.isEmpty)
        XCTAssertEqual(updates, 0)
        result.latencyMs = 23
        await withCheckedContinuation { cont in
            model.refreshPeers(background: true) { cont.resume() }
        }
        XCTAssertEqual(renders.map(\.peers), [[result.desktop]])
        XCTAssertEqual(updates, 1)
        result.service = .timeout
        result.latencyMs = nil
        await withCheckedContinuation { cont in
            model.refreshPeers(background: true) { cont.resume() }
        }
        XCTAssertEqual(renders.count, 2)
        XCTAssertEqual(model.peers, [result.desktop])
        XCTAssertFalse(renders.contains { $0.discovering || $0.peers.isEmpty })
    }
}
