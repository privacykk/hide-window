import CoreGraphics
import XCTest

@testable import HideWindowCore

/// 基准屏幕：可见区 (0, 0, 1920, 1055)，主屏全高 1117。
private enum Fixture {
    static let focus = ScreenSpace(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1117),
        visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055),
        scale: 2,
        isPrimary: true
    )

    static let leftScreen = ScreenSpace(
        id: 2,
        frame: CGRect(x: -1440, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: -1440, y: 0, width: 1440, height: 875),
        scale: 1,
        isPrimary: false
    )

    static let window = CGSize(width: 800, height: 600)
    static let exposed: CGFloat = 15
}

final class PlacementSolverTests: XCTestCase {

    // G1
    func testCollapsedLeft() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .left,
            screen: Fixture.focus,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: 300, y: 200)
        )
        XCTAssertEqual(rect.origin.x, -785, accuracy: 0.001)
        XCTAssertEqual(rect.origin.y, 200, accuracy: 0.001)
    }

    // G2
    func testExpandedLeft() {
        let rect = PlacementSolver.expandedRect(
            windowSize: Fixture.window,
            edge: .left,
            screen: Fixture.focus,
            currentOrigin: CGPoint(x: -785, y: 200)
        )
        XCTAssertEqual(rect.origin.x, 0, accuracy: 0.001)
        XCTAssertEqual(rect.origin.y, 200, accuracy: 0.001)
    }

    // G3
    func testCollapsedRight() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .right,
            screen: Fixture.focus,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: 300, y: 200)
        )
        XCTAssertEqual(rect.origin.x, 1905, accuracy: 0.001)
    }

    // G4
    func testExpandedRight() {
        let rect = PlacementSolver.expandedRect(
            windowSize: Fixture.window,
            edge: .right,
            screen: Fixture.focus,
            currentOrigin: CGPoint(x: 1905, y: 200)
        )
        XCTAssertEqual(rect.origin.x, 1120, accuracy: 0.001)
    }

    // G5
    func testCollapsedTop() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .top,
            screen: Fixture.focus,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: 300, y: 400)
        )
        XCTAssertEqual(rect.origin.y, 1040, accuracy: 0.001)
        XCTAssertEqual(rect.origin.x, 300, accuracy: 0.001)
    }

    // G6
    func testExpandedTop() {
        let rect = PlacementSolver.expandedRect(
            windowSize: Fixture.window,
            edge: .top,
            screen: Fixture.focus,
            currentOrigin: CGPoint(x: 300, y: 1040)
        )
        XCTAssertEqual(rect.origin.y, 455, accuracy: 0.001)
    }

    // G7
    func testCollapsedBottom() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .bottom,
            screen: Fixture.focus,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: 300, y: 200)
        )
        XCTAssertEqual(rect.origin.y, -585, accuracy: 0.001)
    }

    // G8
    func testExpandedBottom() {
        let rect = PlacementSolver.expandedRect(
            windowSize: Fixture.window,
            edge: .bottom,
            screen: Fixture.focus,
            currentOrigin: CGPoint(x: 300, y: -585)
        )
        XCTAssertEqual(rect.origin.y, 0, accuracy: 0.001)
    }

    // G9 正交轴夹取
    func testPerpendicularAxisIsClamped() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .left,
            screen: Fixture.focus,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: 300, y: 1000)
        )
        XCTAssertEqual(rect.origin.y, 455, accuracy: 0.001, "应夹取到 1055 - 600")
    }

    // G10 窗口高于屏幕
    func testTallWindowClampsToZero() {
        let tall = CGSize(width: 800, height: 1200)
        let rect = PlacementSolver.collapsedRect(
            windowSize: tall,
            edge: .left,
            screen: Fixture.focus,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: 100, y: 1000)
        )
        XCTAssertEqual(rect.origin.y, 0, accuracy: 0.001)
    }

    func testAutoScaleTallWindow() {
        let tall = CGSize(width: 800, height: 1200)
        let fitting = PlacementSolver.fitSize(
            windowSize: tall,
            screen: Fixture.focus,
            autoScale: true
        )
        XCTAssertEqual(fitting.height, 1055 * 0.95, accuracy: 1)
        XCTAssertEqual(fitting.width, 800 * (1055 * 0.95 / 1200), accuracy: 1)
    }

    func testNoAutoScaleKeepsSize() {
        let tall = CGSize(width: 800, height: 1200)
        let same = PlacementSolver.fitSize(windowSize: tall, screen: Fixture.focus, autoScale: false)
        XCTAssertEqual(same, tall)
    }

    // G11 暴露宽度为 0
    func testZeroExposedFullyOffscreen() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .left,
            screen: Fixture.focus,
            exposed: 0,
            currentOrigin: CGPoint(x: 300, y: 200)
        )
        XCTAssertEqual(rect.origin.x, -800, accuracy: 0.001)
        XCTAssertEqual(rect.maxX, 0, accuracy: 0.001)
    }

    // G12 暴露宽度 200
    func testLargeExposed() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .left,
            screen: Fixture.focus,
            exposed: 200,
            currentOrigin: CGPoint(x: 300, y: 200)
        )
        XCTAssertEqual(rect.origin.x, -600, accuracy: 0.001)
        XCTAssertEqual(rect.maxX, 200, accuracy: 0.001)
    }

    // M1
    func testCollapsedLeftOnSecondaryScreen() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .left,
            screen: Fixture.leftScreen,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: -1200, y: 100)
        )
        XCTAssertEqual(rect.origin.x, -2225, accuracy: 0.001)
    }

    // M2
    func testCollapsedRightOnSecondaryScreen() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .right,
            screen: Fixture.leftScreen,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: -1200, y: 100)
        )
        XCTAssertEqual(rect.origin.x, -15, accuracy: 0.001)
    }

    // M3
    func testCollapsedTopOnSecondaryScreen() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .top,
            screen: Fixture.leftScreen,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: -1200, y: 100)
        )
        XCTAssertEqual(rect.origin.y, 860, accuracy: 0.001)
    }

    // 上边缘覆盖菜单栏（使用全高）
    func testTopEdgeOverlappingMenuBar() {
        let rect = PlacementSolver.collapsedRect(
            windowSize: Fixture.window,
            edge: .top,
            screen: Fixture.focus,
            exposed: Fixture.exposed,
            currentOrigin: CGPoint(x: 300, y: 400),
            overlapMenuBar: true
        )
        XCTAssertEqual(rect.origin.y, 1117 - 15, accuracy: 0.001)
    }
}