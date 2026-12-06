import CoreGraphics
import XCTest

@testable import HideWindowCore

/// 与 docs/04 §2 的基准一致：可见区 (0, 0, 1920, 1055)，窗口 800 × 600，暴露宽度 15。
private enum Fixture {
    static let primary = ScreenSpace(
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

    static let window = CGRect(x: 300, y: 200, width: 800, height: 600)
    static let exposed: CGFloat = 15
}

final class DockPlannerTests: XCTestCase {

    // G1 / G2：左边
    func test_makePlan_leftEdge_collapsedAndExpandedMatchSpec() throws {
        let plan = try DockPlanner.makePlan(
            windowFrame: Fixture.window,
            screens: [Fixture.primary],
            edge: .left,
            exposed: Fixture.exposed
        )
        XCTAssertEqual(plan.collapsedFrame.origin.x, -785, "0 - 800 + 15")
        XCTAssertEqual(plan.expandedFrame.origin.x, 0, "V.minX")
        XCTAssertEqual(plan.collapsedFrame.origin.y, 200, "正交轴保持原值")
        XCTAssertEqual(plan.screenID, 1)
        XCTAssertEqual(plan.originalFrame, Fixture.window, "原始矩形必须原样保留")
    }

    // G3 / G4：右边
    func test_makePlan_rightEdge_collapsedAndExpandedMatchSpec() throws {
        let plan = try DockPlanner.makePlan(
            windowFrame: Fixture.window,
            screens: [Fixture.primary],
            edge: .right,
            exposed: Fixture.exposed
        )
        XCTAssertEqual(plan.collapsedFrame.origin.x, 1905, "1920 - 15")
        XCTAssertEqual(plan.expandedFrame.origin.x, 1120, "1920 - 800")
    }

    // G5 / G6：上边
    func test_makePlan_topEdge_collapsedAndExpandedMatchSpec() throws {
        let plan = try DockPlanner.makePlan(
            windowFrame: Fixture.window,
            screens: [Fixture.primary],
            edge: .top,
            exposed: Fixture.exposed
        )
        XCTAssertEqual(plan.collapsedFrame.origin.y, 1040, "1055 - 15")
        XCTAssertEqual(plan.expandedFrame.origin.y, 455, "1055 - 600")
        XCTAssertEqual(plan.collapsedFrame.origin.x, 300, "正交轴保持原值")
    }

    // G7 / G8：下边
    func test_makePlan_bottomEdge_collapsedAndExpandedMatchSpec() throws {
        let plan = try DockPlanner.makePlan(
            windowFrame: Fixture.window,
            screens: [Fixture.primary],
            edge: .bottom,
            exposed: Fixture.exposed
        )
        XCTAssertEqual(plan.collapsedFrame.origin.y, -585, "0 - 600 + 15")
        XCTAssertEqual(plan.expandedFrame.origin.y, 0, "V.minY")
    }

    // G9：正交轴夹取
    func test_makePlan_orthogonalAxisClamped_whenWindowNearTop() throws {
        let high = CGRect(x: 300, y: 1000, width: 800, height: 600)
        let plan = try DockPlanner.makePlan(
            windowFrame: high,
            screens: [Fixture.primary],
            edge: .left,
            exposed: Fixture.exposed
        )
        XCTAssertEqual(plan.collapsedFrame.origin.y, 455, "夹到 1055 - 600")
    }

    // G11：暴露宽度为 0 时完全移出屏幕
    func test_makePlan_zeroExposed_windowFullyOffscreen() throws {
        let plan = try DockPlanner.makePlan(
            windowFrame: Fixture.window,
            screens: [Fixture.primary],
            edge: .left,
            exposed: 0
        )
        XCTAssertEqual(plan.collapsedFrame.origin.x, -800, "0 - 800 + 0")
    }

    // G10：开启自动缩放时缩到可见区 95%，但原始矩形不被覆盖
    func test_makePlan_autoScale_shrinksWindowButKeepsOriginalFrame() throws {
        let tall = CGRect(x: 300, y: 100, width: 800, height: 1200)
        let plan = try DockPlanner.makePlan(
            windowFrame: tall,
            screens: [Fixture.primary],
            edge: .left,
            exposed: Fixture.exposed,
            autoScale: true
        )
        XCTAssertEqual(plan.originalFrame, tall, "恢复用的原始矩形不能被改")
        XCTAssertTrue(plan.didResize)
        XCTAssertLessThanOrEqual(plan.windowSize.height, 1055, "缩放后不高于可见区")
        // 等比缩放：高先触顶（1055 × 0.95 ≈ 1002），宽按同比例缩到 ≈ 668
        XCTAssertEqual(plan.windowSize.height, 1002, accuracy: 2)
        XCTAssertEqual(
            plan.windowSize.width / plan.windowSize.height,
            tall.width / tall.height,
            accuracy: 0.01,
            "宽高比必须保持不变"
        )
    }

    // 关闭自动缩放时窗口不缩
    func test_makePlan_noAutoScale_keepsWindowSize() throws {
        let tall = CGRect(x: 300, y: 100, width: 800, height: 1200)
        let plan = try DockPlanner.makePlan(
            windowFrame: tall,
            screens: [Fixture.primary],
            edge: .left,
            exposed: Fixture.exposed
        )
        XCTAssertEqual(plan.windowSize, tall.size)
        XCTAssertFalse(plan.didResize)
    }

    // 多屏：窗口在左屏上，停靠取左屏几何
    func test_makePlan_secondaryScreen_usesOwningScreenGeometry() throws {
        let onLeft = CGRect(x: -1000, y: 100, width: 800, height: 600)
        let plan = try DockPlanner.makePlan(
            windowFrame: onLeft,
            screens: [Fixture.primary, Fixture.leftScreen],
            edge: .left,
            exposed: Fixture.exposed
        )
        XCTAssertEqual(plan.screenID, 2)
        XCTAssertEqual(plan.collapsedFrame.origin.x, -2225, "-1440 - 800 + 15")
        XCTAssertEqual(plan.expandedFrame.origin.x, -1440, "左屏可见区左边界")
    }

    // 完全在屏外的窗口拒绝停靠
    func test_makePlan_offscreenWindow_throws() {
        let far = CGRect(x: 5000, y: 5000, width: 400, height: 300)
        XCTAssertThrowsError(
            try DockPlanner.makePlan(
                windowFrame: far,
                screens: [Fixture.primary],
                edge: .left,
                exposed: Fixture.exposed
            )
        ) { error in
            XCTAssertEqual(error as? DockPlannerError, .windowOffscreen)
        }
    }

    func test_makePlan_zeroSize_throws() {
        let zero = CGRect(x: 100, y: 100, width: 0, height: 0)
        XCTAssertThrowsError(
            try DockPlanner.makePlan(
                windowFrame: zero,
                screens: [Fixture.primary],
                edge: .left,
                exposed: Fixture.exposed
            )
        ) { error in
            XCTAssertEqual(error as? DockPlannerError, .invalidWindowSize)
        }
    }

    func test_makePlan_noScreens_throws() {
        XCTAssertThrowsError(
            try DockPlanner.makePlan(
                windowFrame: Fixture.window,
                screens: [],
                edge: .left,
                exposed: Fixture.exposed
            )
        ) { error in
            XCTAssertEqual(error as? DockPlannerError, .noScreen)
        }
    }
}

final class RestorePlannerTests: XCTestCase {

    func test_target_originalFullyVisible_returnsOriginal() {
        let target = RestorePlanner.target(
            originalFrame: Fixture.window,
            screens: [Fixture.primary]
        )
        XCTAssertEqual(target, Fixture.window)
    }

    func test_target_originalMostlyOffscreen_returnsNil() {
        // 800 宽只露出 320 → 40% < 80%
        let mostlyOut = CGRect(x: -1600, y: 200, width: 800, height: 600)
        XCTAssertNil(RestorePlanner.target(originalFrame: mostlyOut, screens: [Fixture.primary]))
    }

    func test_target_exactlyAtThreshold_isAccepted() {
        // 1000 宽露出 800 → 80%
        let edgeCase = CGRect(x: -200, y: 200, width: 1000, height: 600)
        XCTAssertEqual(
            RestorePlanner.target(originalFrame: edgeCase, screens: [Fixture.primary]),
            edgeCase
        )
    }

    // M6：原屏幕被拔掉
    func test_target_screenWasUnplugged_returnsNil() {
        let wasOnLeft = CGRect(x: -1000, y: 100, width: 800, height: 600)
        XCTAssertNil(RestorePlanner.target(originalFrame: wasOnLeft, screens: [Fixture.primary]))
    }

    /// 回归：窗口横跨两块屏（完全可见），patch 前会被单屏占比误判成"不可恢复"而强制居中。
    func test_target_spanningTwoScreens_returnsOriginal() {
        let spanning = CGRect(x: -300, y: 200, width: 800, height: 600)
        XCTAssertEqual(
            RestorePlanner.target(originalFrame: spanning, screens: [Fixture.leftScreen, Fixture.primary]),
            spanning
        )
    }

    /// 回归：比屏幕还大的窗口，原始位置仍算可用（按跨屏覆盖率判定）。
    func test_target_oversizedWindow_returnsOriginal() {
        let oversized = CGRect(x: -200, y: -100, width: 3000, height: 2000)
        XCTAssertEqual(
            RestorePlanner.target(originalFrame: oversized, screens: [Fixture.primary]),
            oversized
        )
    }

    func test_fallbackRect_centersOnPrimaryVisibleFrame() {
        let size = CGSize(width: 800, height: 600)
        let rect = RestorePlanner.fallbackRect(size: size, screens: [Fixture.leftScreen, Fixture.primary])
        XCTAssertEqual(rect.width, 800)
        XCTAssertEqual(rect.height, 600)
        XCTAssertEqual(rect.midX, Fixture.primary.visibleFrame.midX, accuracy: 0.5)
        XCTAssertEqual(rect.midY, Fixture.primary.visibleFrame.midY, accuracy: 0.5)
    }

    func test_fallbackRect_oversizedWindow_clampedToVisibleFrame() {
        let size = CGSize(width: 4000, height: 3000)
        let rect = RestorePlanner.fallbackRect(size: size, screens: [Fixture.primary])
        XCTAssertEqual(rect.width, Fixture.primary.visibleFrame.width)
        XCTAssertEqual(rect.height, Fixture.primary.visibleFrame.height)
    }

    func test_fallbackRect_noScreens_stillReturnsSaneRect() {
        let rect = RestorePlanner.fallbackRect(size: CGSize(width: 400, height: 300), screens: [])
        XCTAssertEqual(rect.width, 400)
        XCTAssertEqual(rect.height, 300)
    }
}

final class VisibleRatioTests: XCTestCase {

    func test_visibleRatio_halfOverlap_returnsHalf() {
        let rect = CGRect(x: -400, y: 100, width: 800, height: 600)
        XCTAssertEqual(ScreenPicker.visibleRatio(rect, in: Fixture.primary.frame), 0.5, accuracy: 0.0001)
    }

    func test_visibleRatio_fullyInside_returnsOne() {
        XCTAssertEqual(ScreenPicker.visibleRatio(Fixture.window, in: Fixture.primary.frame), 1, accuracy: 0.0001)
    }

    func test_visibleRatio_noOverlap_returnsZero() {
        let outside = CGRect(x: 5000, y: 5000, width: 100, height: 100)
        XCTAssertEqual(ScreenPicker.visibleRatio(outside, in: Fixture.primary.frame), 0, accuracy: 0.0001)
    }

    func test_visibleRatio_zeroAreaRect_returnsZero() {
        let empty = CGRect(x: 10, y: 10, width: 0, height: 0)
        XCTAssertEqual(ScreenPicker.visibleRatio(empty, in: Fixture.primary.frame), 0, accuracy: 0.0001)
    }
}