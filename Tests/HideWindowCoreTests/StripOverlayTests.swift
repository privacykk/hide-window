import CoreGraphics
import Foundation
import XCTest

@testable import HideWindowCore

/// 条带浮层（前台应用盖住条带时的视觉兜底）的纯几何与策略。
///
/// 这块逻辑决定"要不要在屏幕边缘画一条我们自己的条"，判定错了的代价很直观：
/// 该画不画 = 用户以为工具死了；不该画乱画 = 平白在别人窗口上盖一条。
final class StripOverlayTests: XCTestCase {

    private let screen = ScreenSpace(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1117),
        visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055),
        scale: 2,
        isPrimary: true
    )

    private let owner: Int32 = 4242
    private let otherOwner: Int32 = 9999

    // MARK: - 条带矩形

    func testLeftStripIsTheExposedBand() {
        // 收起态：窗口 800 宽，只露 15pt。
        let collapsed = CGRect(x: -785, y: 200, width: 800, height: 600)
        let strip = StripOverlay.stripRect(collapsed: collapsed, edge: .left, screen: screen)
        XCTAssertEqual(strip, CGRect(x: 0, y: 200, width: 15, height: 600))
    }

    func testRightStripIsTheExposedBand() {
        let collapsed = CGRect(x: 1905, y: 30, width: 800, height: 600)
        let strip = StripOverlay.stripRect(collapsed: collapsed, edge: .right, screen: screen)
        XCTAssertEqual(strip, CGRect(x: 1905, y: 30, width: 15, height: 600))
    }

    func testTopStripFollowsMenuBarUnlessOverlapping() {
        // 上边缘默认以可见区顶边（1055）为基准：收起窗口向上越过它，只有 8pt 露出来。
        let collapsed = CGRect(x: 200, y: 1047, width: 600, height: 800)
        XCTAssertEqual(
            StripOverlay.stripRect(collapsed: collapsed, edge: .top, screen: screen),
            CGRect(x: 200, y: 1047, width: 600, height: 8)
        )
        // 允许覆盖菜单栏时以屏幕全高（1117）为基准。
        XCTAssertEqual(
            StripOverlay.stripRect(collapsed: collapsed, edge: .top, screen: screen, overlapMenuBar: true),
            CGRect(x: 200, y: 1047, width: 600, height: 70)
        )
    }

    func testBottomStripIsTheExposedBand() {
        let collapsed = CGRect(x: 200, y: -592, width: 600, height: 600)
        XCTAssertEqual(
            StripOverlay.stripRect(collapsed: collapsed, edge: .bottom, screen: screen),
            CGRect(x: 200, y: 0, width: 600, height: 8)
        )
    }

    func testStripIsClippedByVisibleArea() {
        // 窗口下端越过可见区顶边：条带必须裁到本屏可见区内（高度 155 而不是 600）。
        let collapsed = CGRect(x: 1905, y: 900, width: 800, height: 600)
        let strip = StripOverlay.stripRect(collapsed: collapsed, edge: .right, screen: screen)
        XCTAssertEqual(strip, CGRect(x: 1905, y: 900, width: 15, height: 155))
    }

    func testZeroExposedWidthYieldsNullStrip() {
        // 暴露宽度 0：窗口完全在屏外，没有可画的条。
        let collapsed = CGRect(x: -800, y: 200, width: 800, height: 600)
        XCTAssertTrue(StripOverlay.stripRect(collapsed: collapsed, edge: .left, screen: screen).isNull)
    }

    // MARK: - 显示策略

    func testOffModeNeverShows() {
        let strip = CGRect(x: 0, y: 200, width: 15, height: 600)
        let windows = [
            WindowLayerEntry(owner: otherOwner, frame: CGRect(x: 0, y: 0, width: 1920, height: 1055), isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: CGRect(x: -785, y: 200, width: 800, height: 600), isOnScreen: true),
        ]
        XCTAssertFalse(
            StripOverlay.shouldPresent(mode: .off, strip: strip, windowIndex: 1, owner: owner, windows: windows)
        )
    }

    func testAlwaysModeShowsEvenWhenVisible() {
        let strip = CGRect(x: 0, y: 200, width: 15, height: 600)
        let windows = [WindowLayerEntry(owner: owner, frame: CGRect(x: -785, y: 200, width: 800, height: 600), isOnScreen: true)]
        XCTAssertTrue(
            StripOverlay.shouldPresent(mode: .always, strip: strip, windowIndex: 0, owner: owner, windows: windows)
        )
    }

    func testWhenHiddenModeShowsOnlyWhenStripIsCovered() {
        let strip = CGRect(x: 0, y: 200, width: 15, height: 600)

        let uncovered = [
            WindowLayerEntry(owner: owner, frame: CGRect(x: -785, y: 200, width: 800, height: 600), isOnScreen: true),
        ]
        XCTAssertFalse(
            StripOverlay.shouldPresent(
                mode: .whenHidden,
                strip: strip,
                windowIndex: 0,
                owner: owner,
                windows: uncovered
            ),
            "条带看得见就不要画（视觉零变化）"
        )

        let covered = [
            WindowLayerEntry(owner: otherOwner, frame: CGRect(x: 0, y: 0, width: 1920, height: 1055), isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: CGRect(x: -785, y: 200, width: 800, height: 600), isOnScreen: true),
        ]
        XCTAssertTrue(
            StripOverlay.shouldPresent(
                mode: .whenHidden,
                strip: strip,
                windowIndex: 1,
                owner: owner,
                windows: covered
            ),
            "条带被别的应用盖住 → 用浮层兜底"
        )
    }

    func testSameAppWindowDoesNotTriggerOverlay() {
        // 同一个应用自己的窗口压在条带上：等它自己把窗口提到前面即可，不必额外画一条。
        let strip = CGRect(x: 0, y: 200, width: 15, height: 600)
        let windows = [
            WindowLayerEntry(owner: owner, frame: CGRect(x: 0, y: 0, width: 1920, height: 1055), isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: CGRect(x: -785, y: 200, width: 800, height: 600), isOnScreen: true),
        ]
        XCTAssertFalse(
            StripOverlay.shouldPresent(mode: .whenHidden, strip: strip, windowIndex: 1, owner: owner, windows: windows)
        )
    }

    func testUnknownWindowDoesNotShowOverlay() {
        // 认不出窗口（可能在其他 Space）：宁可维持"看得见窗口自己的边"，也不要凭空画一条。
        let strip = CGRect(x: 0, y: 200, width: 15, height: 600)
        let windows = [WindowLayerEntry(owner: otherOwner, frame: CGRect(x: 0, y: 0, width: 1920, height: 1055), isOnScreen: true)]
        XCTAssertFalse(
            StripOverlay.shouldPresent(mode: .whenHidden, strip: strip, windowIndex: nil, owner: owner, windows: windows)
        )
    }

    func testInvalidStripNeverShows() {
        XCTAssertFalse(
            StripOverlay.shouldPresent(mode: .always, strip: .null, windowIndex: 0, owner: owner, windows: [])
        )
        XCTAssertFalse(
            StripOverlay.shouldPresent(
                mode: .always,
                strip: CGRect(x: 0, y: 0, width: 0, height: 0),
                windowIndex: 0,
                owner: owner,
                windows: []
            )
        )
    }

    // MARK: - 取值

    func testStripOverlayModeClampsUnknownValues() {
        XCTAssertEqual(StripOverlayMode.clamped(0), .off)
        XCTAssertEqual(StripOverlayMode.clamped(1), .whenHidden)
        XCTAssertEqual(StripOverlayMode.clamped(2), .always)
        XCTAssertEqual(StripOverlayMode.clamped(9), .whenHidden, "非法值回落到默认")
        XCTAssertEqual(StripOverlayMode.default, .whenHidden)
    }
}