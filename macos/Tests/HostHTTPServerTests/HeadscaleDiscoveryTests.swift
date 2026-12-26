import XCTest
@testable import TailRemote

final class HeadscaleDiscoveryTests: XCTestCase {
    func testOfflineDiscoveryContract() throws {
        // Keep the same no-network checks available in CLT-only release builds.
        try HeadscaleChecks.run()
    }

    func testValidPinnedNetwork() throws {
        let network = try XCTUnwrap(HeadscaleNetwork(name: "example", suffix: "mesh.example.test"))
        XCTAssertFalse(network.accepts(host: "user@desktop.mesh.example.test"))
        XCTAssertFalse(network.accepts(host: "desktop.invalid.test"))
        XCTAssertTrue(network.accepts(host: "desktop.mesh.example.test"))
        XCTAssertNil(HeadscaleNetwork(name: "example", suffix: "mesh..test"))
    }
}
