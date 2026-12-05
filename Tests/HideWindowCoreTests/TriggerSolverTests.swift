import CoreGraphics
import XCTest

@testable import HideWindowCore

final class TriggerSolverTests: XCTestCase {

    private let screen = ScreenSpace(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1117),
        visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055),
        scale: 2,
        isPrimary: true
    )

    private let window = CGSize(width: 800, height: 600)

    func testLeftTriggerSitsInsideScreen() {
        let collapsed = CGRect(x: -785, y: 200, width: 800, height: 600)
        let trigger = TriggerSolver.triggerRect(
            collapsed: collapsed,
            edge: .left,
            screen: screen,
            exposed: 15,
            extend: 3
        )
        XCTAssertEqual(trigger.minX, 0, accuracy: 0.001)
        XCTAssertEqual(trigger.width, 18, accuracy: 0.001, "15pt 条带 + 3pt 延伸")
        XCTAssertEqual(trigger.minY, 200, accuracy: 0.001)
        XCTAssertEqual(trigger.height, 600, accuracy: 0.001)
    }

    func testRightTriggerSitsInsideScreen() {
        let collapsed = CGRect(x: 1905, y: 200, width: 800, height: 600)
        let trigger = TriggerSolver.triggerRect(
            collapsed: collapsed,
            edge: .right,
            screen: screen,
            exposed: 15,
            extend: 3
        )
        XCTAssertEqual(trigger.maxX, 1920, accuracy: 0.001)
        XCTAssertEqual(trigger.width, 18, accuracy: 0.001)
    }

    func testTopTriggerIsClippedByScreen() {
        let collapsed = CGRect(x: 300, y: 1040, width: 800, height: 600)
        let trigger = TriggerSolver.triggerRect(
            collapsed: collapsed,
            edge: .top,
            screen: screen,
            exposed: 15,
            extend: 3
        )
        XCTAssertEqual(trigger.maxY, 1055, accuracy: 0.001)
        XCTAssertEqual(trigger.height, 18, accuracy: 0.001)
    }

    func testZeroExposedDegeneratesToEdgeLine() {
        let collapsed = CGRect(x: -800, y: 200, width: 800, height: 600)
        let trigger = TriggerSolver.triggerRect(
            collapsed: collapsed,
            edge: .left,
            screen: screen,
            exposed: 0,
            extend: 0
        )
        XCTAssertFalse(trigger.isEmpty)
        XCTAssertLessThanOrEqual(trigger.width, 1.001)
    }

    func testLeaveRectShrinksFromDockedSide() {
        let expanded = CGRect(x: 0, y: 200, width: 800, height: 600)
        let leave = TriggerSolver.leaveRect(expanded: expanded, edge: .left, exposed: 15, extend: 3)
        XCTAssertEqual(leave.minX, 18, accuracy: 0.001)
        XCTAssertEqual(leave.width, 782, accuracy: 0.001)
        XCTAssertEqual(leave.height, 600, accuracy: 0.001)
    }

    func testLeaveRectBottom() {
        let expanded = CGRect(x: 300, y: 0, width: 800, height: 600)
        let leave = TriggerSolver.leaveRect(expanded: expanded, edge: .bottom, exposed: 8, extend: 3)
        XCTAssertEqual(leave.minY, 0, accuracy: 0.001)
        XCTAssertEqual(leave.height, 589, accuracy: 0.001)
    }
}