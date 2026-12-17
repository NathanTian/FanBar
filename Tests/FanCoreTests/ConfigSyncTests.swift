import XCTest
import FanCore

final class ConfigSyncTests: XCTestCase {
    let automatic = DaemonStatus(config: FanConfig(), controlling: false, lastError: nil, state: .automatic)
    var fixed: DaemonStatus {
        var cfg = FanConfig()
        cfg.mode = .fixed
        return DaemonStatus(config: cfg, controlling: true, lastError: nil, state: .manual)
    }

    func testLostUpdateThenReconnect() {
        var s = ConfigSync()
        s.receive(fixed, revision: 0)
        let rev = s.edit(automatic.config)
        s.receive(nil, revision: rev)
        XCTAssertFalse(s.pending)
        XCTAssertNil(s.status)
        s.receive(fixed, revision: rev)
        XCTAssertEqual(s.status?.config.mode, .fixed)
        XCTAssertNotNil(s.unconfirmedEdit)
        s.receive(automatic, revision: rev)
        XCTAssertNil(s.unconfirmedEdit)
    }

    func testOutdatedRequestsCannotOverwriteDraftOrReply() {
        var s = ConfigSync()
        let first = s.edit(fixed.config)
        let second = s.edit(automatic.config)
        XCTAssertFalse(s.receive(fixed, revision: 0))
        XCTAssertTrue(s.pending)
        XCTAssertTrue(s.receive(automatic, revision: second))
        XCTAssertFalse(s.receive(fixed, revision: first))
        XCTAssertEqual(s.status?.state, .automatic)
    }

    func testLegacyServiceStateRemainsUnknown() throws {
        let old = DaemonStatus(config: FanConfig(), controlling: false, lastError: nil)
        let decoded = try JSONDecoder().decode(DaemonStatus.self, from: JSONEncoder().encode(old))
        XCTAssertNil(decoded.state)
    }
}
