import XCTest
import FanCore

final class OverheatGuardTests: XCTestCase {
    func testHysteresisRequiresConsecutiveValidSamples() {
        var g = OverheatGuard()
        let steps: [(Double?, Bool)] = [(80, false), (94.9, false), (95, true), (94, true),
                                        (82, true), (nil, true), (82, true), (85, true),
                                        (84.9, true), (84.9, false), (94, false), (96, true)]
        for (t, expected) in steps { XCTAssertEqual(g.update(t), expected, "\(String(describing: t))") }
    }

    func testNoTemperatureAtStartup() {
        var g = OverheatGuard()
        XCTAssertTrue(g.update(nil))
        XCTAssertTrue(g.update(.nan))
        XCTAssertTrue(g.update(88))
    }
}
