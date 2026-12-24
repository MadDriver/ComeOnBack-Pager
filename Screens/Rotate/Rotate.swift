import XCTest

/// Only a UI test can turn the simulator, and iPadOS boxes a landscape-only app into the
/// middle of an upright screen. The simulator stays turned after this ends.
final class Rotate: XCTestCase {
    @MainActor
    func testTurnToLandscape() {
        XCUIApplication().launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
    }
}
