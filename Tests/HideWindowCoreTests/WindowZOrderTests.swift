import CoreGraphics
import Foundation
import XCTest

@testable import HideWindowCore

/// 窗口层级判定：「滑出来的窗口在下一层」这个真机 Bug 的核心逻辑。
///
/// 纯函数穷举三件事：
/// 1. 在窗口服务器列表里按"同进程 + 位置最近"认回目标窗口；
/// 2. 目标窗口上面有没有**别的应用**的窗口盖住足够面积（同一个应用自己的窗口不算，
///    那种情况 `AXRaise` 就能解决）；
/// 3. **当前 Space 里看不见的窗口不能激活应用**，否则鼠标一划系统会跟着切 Space。
final class WindowZOrderTests: XCTestCase {

    private let owner: Int32 = 4242
    private let otherOwner: Int32 = 9999

    /// 展开后的窗口矩形：(0, 0, 800, 600)
    private let expanded = CGRect(x: 0, y: 0, width: 800, height: 600)

    // MARK: - 认窗口

    func testMatchPicksClosestWindowOfSameOwner() {
        let windows = [
            WindowLayerEntry(owner: otherOwner, frame: expanded, isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: CGRect(x: 2000, y: 0, width: 800, height: 600), isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: CGRect(x: 10, y: 0, width: 800, height: 600), isOnScreen: true),
        ]
        XCTAssertEqual(WindowZOrder.match(owner: owner, near: expanded, in: windows), 2)
    }

    func testMatchIgnoresOtherOwners() {
        let windows = [
            WindowLayerEntry(owner: otherOwner, frame: expanded, isOnScreen: true),
        ]
        XCTAssertNil(WindowZOrder.match(owner: owner, near: expanded, in: windows))
    }

    func testMatchRejectsWindowsFartherThanTolerance() {
        let far = CGRect(x: 5000, y: 5000, width: 800, height: 600)
        let windows = [WindowLayerEntry(owner: owner, frame: far, isOnScreen: true)]
        XCTAssertNil(WindowZOrder.match(owner: owner, near: expanded, in: windows))
    }

    func testMatchToleranceCoversPositionDriftAfterWake() {
        let windows = [
            WindowLayerEntry(owner: owner, frame: expanded.offsetBy(dx: 100, dy: -80), isOnScreen: true),
        ]
        XCTAssertEqual(
            WindowZOrder.match(owner: owner, near: expanded, in: windows),
            0,
            "唤醒后位置会变，容差内仍要能认回同一条窗口"
        )
    }

    // MARK: - 可见性

    func testIsOnScreenReadsFlagAndHandlesMissingIndex() {
        let windows = [
            WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: false),
            WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true),
        ]
        XCTAssertFalse(WindowZOrder.isOnScreen(windows, at: 0))
        XCTAssertTrue(WindowZOrder.isOnScreen(windows, at: 1))
        XCTAssertFalse(WindowZOrder.isOnScreen(windows, at: nil))
        XCTAssertFalse(WindowZOrder.isOnScreen(windows, at: 9))
    }

    // MARK: - 遮挡

    func testWindowCoveredByOtherAppIsObscured() {
        let cover = CGRect(x: -200, y: -200, width: 1920, height: 1080)
        let windows = [
            WindowLayerEntry(owner: otherOwner, frame: cover, isOnScreen: true),   // 在前
            WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true),      // 目标在后
        ]
        XCTAssertTrue(WindowZOrder.isObscured(frame: expanded, at: 1, owner: owner, in: windows))
    }

    func testWindowAlreadyInFrontIsNotObscured() {
        let windows = [
            WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true),      // 目标在最前
            WindowLayerEntry(owner: otherOwner, frame: expanded, isOnScreen: true),
        ]
        XCTAssertFalse(WindowZOrder.isObscured(frame: expanded, at: 0, owner: owner, in: windows))
    }

    func testOwnAppSiblingWindowIsNotCountedAsObscuring() {
        // 同一个应用自己的窗口压在上面：AXRaise 就能解决，不需要抢焦点。
        let windows = [
            WindowLayerEntry(owner: owner, frame: expanded.insetBy(dx: 10, dy: 10), isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true),
        ]
        XCTAssertFalse(WindowZOrder.isObscured(frame: expanded, at: 1, owner: owner, in: windows))
    }

    func testTinyOverlapIsNotTreatedAsObscured() {
        // 只盖住右下角 20×20：不该因为一条浮动面板就激活应用。
        let corner = CGRect(x: 790, y: 590, width: 200, height: 200)
        let windows = [
            WindowLayerEntry(owner: otherOwner, frame: corner, isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true),
        ]
        XCTAssertFalse(
            WindowZOrder.isObscured(frame: expanded, at: 1, owner: owner, in: windows),
            "2% 阈值：边角小面积重叠不算遮挡"
        )
    }

    func testWindowBehindButNotOverlappingIsNotObscured() {
        let far = CGRect(x: 1500, y: 0, width: 400, height: 400)
        let windows = [
            WindowLayerEntry(owner: otherOwner, frame: far, isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true),
        ]
        XCTAssertFalse(WindowZOrder.isObscured(frame: expanded, at: 1, owner: owner, in: windows))
    }

    func testEmptyFrameIsNotObscured() {
        let windows = [
            WindowLayerEntry(owner: otherOwner, frame: CGRect(x: -500, y: -500, width: 4000, height: 4000), isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: .zero, isOnScreen: true),
        ]
        XCTAssertFalse(WindowZOrder.isObscured(frame: .zero, at: 1, owner: owner, in: windows))
    }

    // MARK: - 置顶策略

    func testRaiseOnlyNeverActivates() {
        let windows = [
            WindowLayerEntry(owner: otherOwner, frame: expanded, isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true),
        ]
        XCTAssertFalse(
            WindowZOrder.needsAppActivation(mode: .raiseOnly, frame: expanded, index: 1, owner: owner, windows: windows),
            "raiseOnly：绝不抢焦点"
        )
    }

    func testAlwaysActivateActivatesEvenWithoutOverlap() {
        let windows = [WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true)]
        XCTAssertTrue(
            WindowZOrder.needsAppActivation(
                mode: .alwaysActivate,
                frame: expanded,
                index: 0,
                owner: owner,
                windows: windows
            )
        )
    }

    func testActivateWhenObscuredFollowsCoverage() {
        let uncovered = [WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true)]
        XCTAssertFalse(
            WindowZOrder.needsAppActivation(
                mode: .activateWhenObscured,
                frame: expanded,
                index: 0,
                owner: owner,
                windows: uncovered
            )
        )

        let covered = [
            WindowLayerEntry(owner: otherOwner, frame: expanded, isOnScreen: true),
            WindowLayerEntry(owner: owner, frame: expanded, isOnScreen: true),
        ]
        XCTAssertTrue(
            WindowZOrder.needsAppActivation(
                mode: .activateWhenObscured,
                frame: expanded,
                index: 1,
                owner: owner,
                windows: covered
            )
        )
    }

    func testUnknownIndexNeverActivates() {
        let windows = [WindowLayerEntry(owner: otherOwner, frame: expanded, isOnScreen: true)]
        XCTAssertFalse(
            WindowZOrder.needsAppActivation(
                mode: .activateWhenObscured,
                frame: expanded,
                index: nil,
                owner: owner,
                windows: windows
            ),
            "认不出窗口时不激活（避免误把别的应用切到前台）"
        )
    }

    // MARK: - 设置项取值

    func testRevealZOrderClampsUnknownValuesToDefault() {
        XCTAssertEqual(RevealZOrder.clamped(0), .raiseOnly)
        XCTAssertEqual(RevealZOrder.clamped(1), .activateWhenObscured)
        XCTAssertEqual(RevealZOrder.clamped(2), .alwaysActivate)
        XCTAssertEqual(RevealZOrder.clamped(99), .activateWhenObscured, "非法值回落到默认")
        XCTAssertEqual(RevealZOrder.clamped(-3), .activateWhenObscured)
    }
}