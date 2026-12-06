import CoreGraphics
import Foundation
import XCTest

@testable import HideWindowCore

/// 状态机回放测试：对应 docs/04 §3 的 S1–S12 与 docs/01 §5 的边界情况。
final class DockStateMachineTests: XCTestCase {

    private let screen = ScreenSpace(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1117),
        visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055),
        scale: 2,
        isPrimary: true
    )

    private var secondScreen: ScreenSpace {
        ScreenSpace(
            id: 2,
            frame: CGRect(x: -1440, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: -1440, y: 0, width: 1440, height: 875),
            scale: 1,
            isPrimary: false
        )
    }

    private let windowFrame = CGRect(x: 300, y: 200, width: 800, height: 600)
    private let idA = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
    private let idB = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000002")!

    /// 默认关掉动画，让命令可逐帧比较。
    private func machine(
        preferences: DockPreferences = DockPreferences(animationDuration: 0)
    ) -> DockStateMachine {
        DockStateMachine(preferences: preferences, screens: [screen])
    }

    private func dockLeft(_ machine: inout DockStateMachine, id: UUID, frame: CGRect? = nil) -> DockTransition {
        machine.handle(
            .dock(
                id: id,
                windowFrame: frame ?? windowFrame,
                title: "窗口 \(id.uuidString.prefix(1))",
                edge: .left,
                screens: [screen]
            )
        )
    }

    // MARK: - S1 / S2 停靠 → 展开 → 收起

    func testDockEmitsCollapsedMoveAndStartsPolling() {
        var state = machine()
        let transition = dockLeft(&state, id: idA)

        XCTAssertEqual(state.dockedCount, 1)
        XCTAssertEqual(
            transition.commands,
            [
                .move(id: idA, frame: CGRect(x: -785, y: 200, width: 800, height: 600), resize: false, animated: false),
                .startHoverPolling,
            ]
        )
        XCTAssertTrue(transition.itemsChanged)
        XCTAssertEqual(transition.notices, [.docked(title: "窗口 A", edge: .left)])
    }

    func testPointerInBandExpandsAndLeavingCollapses() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let expand = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))
        XCTAssertTrue(state.items[0].isExpanded)
        XCTAssertEqual(
            expand.commands,
            [
                // 先置顶，再滑动：否则滑出来的窗口会停在别的窗口下面。
                .raise(id: idA),
                .move(id: idA, frame: CGRect(x: 0, y: 200, width: 800, height: 600), resize: false, animated: false),
            ]
        )
        XCTAssertEqual(expand.notices, [.expanded(title: "窗口 A")])

        let collapse = state.handle(.pointerTick(pointer: CGPoint(x: 900, y: 500), modifiers: []))
        XCTAssertFalse(state.items[0].isExpanded)
        XCTAssertEqual(
            collapse.commands,
            [.move(id: idA, frame: CGRect(x: -785, y: 200, width: 800, height: 600), resize: false, animated: false)]
        )
        XCTAssertEqual(collapse.notices, [.collapsed(title: "窗口 A")])
    }

    func testOffscreenItemIsNotExpandedAndExpandedOneIsCollapsed() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        // 明确在别的 Space：鼠标划过条带也不该展开（否则会凭空展开看不见的窗口，
        // 甚至把那个应用激活、带着用户切 Space）。
        let offscreenTick = state.handle(
            .pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: [], offscreen: [idA])
        )
        XCTAssertFalse(state.items[0].isExpanded)
        XCTAssertTrue(offscreenTick.isEmpty, "不可见窗口不参与触发")

        // 展开状态下变成不可见（切到别的 Space）：立刻收起。
        _ = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))
        XCTAssertTrue(state.items[0].isExpanded)
        let hidden = state.handle(
            .pointerTick(pointer: CGPoint(x: 400, y: 500), modifiers: [], offscreen: [idA])
        )
        XCTAssertFalse(state.items[0].isExpanded)
        XCTAssertEqual(
            hidden.commands,
            [.move(id: idA, frame: CGRect(x: -785, y: 200, width: 800, height: 600), resize: false, animated: false)]
        )
    }

    func testRepeatedTicksDoNotProduceCommands() {
        var state = machine()
        _ = dockLeft(&state, id: idA)
        _ = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))

        let second = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))
        XCTAssertTrue(second.isEmpty, "同一状态重复轮询不应产生命令（不变式：无抖动）")

        let stillInside = state.handle(.pointerTick(pointer: CGPoint(x: 400, y: 500), modifiers: []))
        XCTAssertTrue(stillInside.isEmpty, "鼠标在窗口内部来回移动不应产生命令")
    }

    func testHoverTickWithoutItemsIsInert() {
        var state = machine()
        let transition = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))
        XCTAssertTrue(transition.isEmpty, "无停靠项时不轮询、不产生命令（不变式 4）")
    }

    // MARK: - S3 / S4 幂等与换边

    func testDockingSameWindowSameEdgeIsIdempotent() {
        var state = machine()
        _ = dockLeft(&state, id: idA)
        let transition = dockLeft(&state, id: idA)

        XCTAssertTrue(transition.commands.isEmpty)
        XCTAssertFalse(transition.itemsChanged)
        XCTAssertEqual(state.dockedCount, 1)
    }

    func testRetargetKeepsOriginalFrameAndMovesToNewEdge() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let transition = state.handle(
            .dock(id: idA, windowFrame: windowFrame, title: "窗口 A", edge: .right, screens: [screen])
        )
        XCTAssertEqual(
            transition.commands,
            [.move(id: idA, frame: CGRect(x: 1905, y: 200, width: 800, height: 600), resize: false, animated: false)]
        )
        XCTAssertEqual(transition.notices, [.redocked(title: "窗口 A", edge: .right)])
        XCTAssertEqual(state.items[0].originalFrame, windowFrame, "换边不得覆盖原始矩形")
        XCTAssertEqual(state.items[0].edge, .right)
        XCTAssertFalse(state.items[0].isExpanded)
    }

    // MARK: - S5 / S6 互斥与取消

    func testTwoWindowsOnSameScreenAreMutuallyExclusive() {
        var state = machine()
        _ = dockLeft(&state, id: idA)
        _ = state.handle(
            .dock(id: idB, windowFrame: CGRect(x: 400, y: 700, width: 500, height: 300), title: "B", edge: .right, screens: [screen])
        )
        _ = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 200), modifiers: []))

        let second = state.handle(.pointerTick(pointer: CGPoint(x: 1915, y: 800), modifiers: []))
        XCTAssertEqual(state.expandedCount, 1, "同一屏幕最多一个展开项")
        XCTAssertTrue(state.items.first { $0.id == idB }?.isExpanded == true)
        XCTAssertEqual(second.commands.count, 3, "先收起 A，再置顶 + 展开 B")
        guard case .move(let collapseID, _, _, _) = second.commands.first else {
            return XCTFail("第一条命令应是收起 A")
        }
        XCTAssertEqual(collapseID, idA)
        XCTAssertEqual(second.commands[1], .raise(id: idB), "展开前先置顶 B")
    }

    func testMultipleWindowsInSameAppStayIndependent() {
        var state = machine()
        _ = dockLeft(&state, id: idA)
        _ = state.handle(
            .dock(id: idB, windowFrame: CGRect(x: 500, y: 300, width: 400, height: 400), title: "B", edge: .left, screens: [screen])
        )
        _ = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 200), modifiers: []))

        XCTAssertTrue(state.items.first { $0.id == idA }?.isExpanded == true)
        XCTAssertFalse(state.items.first { $0.id == idB }?.isExpanded == true, "B10：另一个窗口不受影响")
    }

    func testUndockRestoresOriginalFrameAndStopsPolling() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let transition = state.handle(.undock(id: idA))
        XCTAssertEqual(state.dockedCount, 0)
        XCTAssertEqual(
            transition.commands,
            [.restore(id: idA, frame: windowFrame, resize: false), .stopHoverPolling]
        )
        XCTAssertEqual(transition.notices, [.undocked(title: "窗口 A")])
    }

    func testUndockUnknownIDReportsNothingDocked() {
        var state = machine()
        let transition = state.handle(.undock(id: idA))
        XCTAssertEqual(transition.notices, [.nothingDocked])
        XCTAssertTrue(transition.commands.isEmpty)
    }

    func testUndockAllRestoresEveryWindow() {
        var state = machine()
        _ = dockLeft(&state, id: idA)
        _ = state.handle(
            .dock(id: idB, windowFrame: CGRect(x: 500, y: 300, width: 400, height: 400), title: "B", edge: .right, screens: [screen])
        )

        let transition = state.handle(.undockAll)
        XCTAssertEqual(state.dockedCount, 0)
        XCTAssertEqual(transition.commands.filter { if case .restore = $0 { return true } else { return false } }.count, 2)
        XCTAssertEqual(transition.commands.last, .stopHoverPolling)
        XCTAssertEqual(transition.notices, [.undockedAll(count: 2)])
    }

    // MARK: - S7 窗口关闭 / B3 最小化 / B4 全屏 / B1 外部拖动

    func testWindowClosedRemovesSilentlyWithoutRestore() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let transition = state.handle(.windowClosed(id: idA))
        XCTAssertEqual(state.dockedCount, 0)
        XCTAssertEqual(transition.commands, [.forget(id: idA), .stopHoverPolling], "不写窗口位置")
        XCTAssertEqual(transition.notices, [.windowGone(title: "窗口 A", reason: .closed)])
    }

    func testWindowMinimizedRestoresOriginalFrame() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let transition = state.handle(.windowMinimized(id: idA))
        XCTAssertEqual(state.dockedCount, 0)
        XCTAssertEqual(transition.commands, [.restore(id: idA, frame: windowFrame, resize: false), .stopHoverPolling])
        XCTAssertEqual(transition.notices, [.windowGone(title: "窗口 A", reason: .minimized)])
    }

    func testWindowFullScreenDropsRecordWithoutMoving() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let transition = state.handle(.windowFullScreen(id: idA))
        XCTAssertEqual(transition.commands, [.forget(id: idA), .stopHoverPolling])
        XCTAssertEqual(transition.notices, [.windowGone(title: "窗口 A", reason: .fullScreen)])
    }

    func testExternalMoveForgetsWithoutRestore() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let transition = state.handle(.windowMovedExternally(id: idA))
        XCTAssertEqual(transition.commands, [.forget(id: idA), .stopHoverPolling], "用户自己拖走了，不要再动它")
        XCTAssertEqual(transition.notices, [.windowGone(title: "窗口 A", reason: .movedExternally)])
    }

    // MARK: - S8 切 Space

    func testSpaceChangeCollapsesExpandedItems() {
        var state = machine()
        _ = dockLeft(&state, id: idA)
        _ = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))
        XCTAssertTrue(state.items[0].isExpanded)

        let transition = state.handle(.spaceChanged)
        XCTAssertFalse(state.items[0].isExpanded)
        XCTAssertEqual(
            transition.commands,
            [.move(id: idA, frame: CGRect(x: -785, y: 200, width: 800, height: 600), resize: false, animated: false)]
        )
    }

    func testSpaceChangeKeepsExpandedWhenRespectSpacesIsOff() {
        var state = machine(preferences: DockPreferences(animationDuration: 0, respectSpaces: false))
        _ = dockLeft(&state, id: idA)
        _ = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))

        let transition = state.handle(.spaceChanged)
        XCTAssertTrue(state.items[0].isExpanded, "关闭「尊重 Space」时切 Space 不收起")
        XCTAssertTrue(transition.commands.isEmpty)
    }

    // MARK: - S9 / S10 权限与总开关

    func testPermissionLostRestoresAndClears() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let transition = state.handle(.permissionLost)
        XCTAssertEqual(state.dockedCount, 0)
        XCTAssertEqual(
            transition.commands,
            [.restore(id: idA, frame: windowFrame, resize: false), .stopHoverPolling]
        )
    }

    func testDisablePreferencesRestoresEverything() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let transition = state.handle(.preferencesChanged(DockPreferences(enabled: false)))
        XCTAssertEqual(state.dockedCount, 0)
        XCTAssertEqual(transition.commands.last, .stopHoverPolling)
        XCTAssertTrue(transition.commands.contains(.restore(id: idA, frame: windowFrame, resize: false)))
    }

    func testDisabledStateIgnoresPointerTicks() {
        var state = machine(preferences: DockPreferences(enabled: false, animationDuration: 0))
        let transition = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))
        XCTAssertTrue(transition.isEmpty)
    }

    // MARK: - 设置变更即时生效

    func testExposedWidthChangeRepositionsCollapsedWindow() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        let transition = state.handle(.preferencesChanged(DockPreferences(exposedLeft: 30, animationDuration: 0)))
        XCTAssertEqual(
            transition.commands,
            [.move(id: idA, frame: CGRect(x: -770, y: 200, width: 800, height: 600), resize: false, animated: false)],
            "-800 + 30"
        )
    }

    func testPreferencesChangeKeepsExpandedState() {
        var state = machine()
        _ = dockLeft(&state, id: idA)
        _ = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))

        let transition = state.handle(.preferencesChanged(DockPreferences(exposedLeft: 30, animationDuration: 0)))
        XCTAssertTrue(state.items[0].isExpanded, "改设置不应把展开窗口打回收起")
        XCTAssertEqual(
            transition.commands,
            [.move(id: idA, frame: CGRect(x: 0, y: 200, width: 800, height: 600), resize: false, animated: false)]
        )
    }

    // MARK: - 停靠失败路径

    func testDockingFullyOffscreenWindowFails() {
        var state = machine()
        let transition = state.handle(
            .dock(
                id: idA,
                windowFrame: CGRect(x: -5000, y: -5000, width: 800, height: 600),
                title: "离屏窗口",
                edge: .left,
                screens: [screen]
            )
        )
        XCTAssertEqual(transition.notices, [.dockFailed(title: "离屏窗口", error: .windowOffscreen)])
        XCTAssertEqual(state.dockedCount, 0)
    }

    func testDockingWithoutScreensFails() {
        var state = machine()
        let transition = state.handle(
            .dock(id: idA, windowFrame: windowFrame, title: "窗口", edge: .left, screens: [])
        )
        XCTAssertEqual(transition.notices, [.dockFailed(title: "窗口", error: .noScreen)])
        XCTAssertEqual(state.dockedCount, 0)
    }

    // MARK: - 自动缩放

    func testAutoScaleResizesOnceAndRestoresSize() {
        var state = machine(preferences: DockPreferences(autoScalesOversized: true, animationDuration: 0))
        let oversized = CGRect(x: 100, y: 100, width: 3000, height: 2000)
        let transition = dockLeft(&state, id: idA, frame: oversized)

        guard case .move(_, let frame, let resize, _) = transition.commands.first else {
            return XCTFail("应有一条移动命令")
        }
        XCTAssertTrue(resize, "超大窗口需要先缩尺寸")
        XCTAssertEqual(frame.size.height, 1055 * 0.95, accuracy: 1, "缩到可见区 95%")
        XCTAssertEqual(frame.origin.x, 0 - frame.size.width + 15, accuracy: 0.001)

        let restore = state.handle(.undock(id: idA))
        XCTAssertEqual(
            restore.commands.first,
            .restore(id: idA, frame: oversized, resize: true),
            "超屏窗口的原始位置仍算可用（覆盖率判定），恢复时要把尺寸改回原始值"
        )
    }

    // MARK: - 多屏

    func testDockingOnSecondScreenUsesThatScreenGeometry() {
        var state = machine()
        _ = state.handle(.screensChanged([screen, secondScreen]))
        _ = state.handle(
            .dock(
                id: idA,
                windowFrame: CGRect(x: -1000, y: 100, width: 800, height: 600),
                title: "副屏窗口",
                edge: .right,
                screens: [screen, secondScreen]
            )
        )
        XCTAssertEqual(state.items[0].screenID, secondScreen.id)
        XCTAssertEqual(
            state.items[0].collapsedFrame,
            CGRect(x: -15, y: 100, width: 800, height: 600),
            "-1440 + 1440 - 15"
        )
    }

    func testScreenLostFallsBackToPrimaryCenter() {
        var state = machine()
        _ = state.handle(.screensChanged([screen, secondScreen]))
        _ = state.handle(
            .dock(
                id: idA,
                windowFrame: CGRect(x: -1000, y: 100, width: 800, height: 600),
                title: "副屏窗口",
                edge: .left,
                screens: [screen, secondScreen]
            )
        )

        let transition = state.handle(.screensChanged([screen]))
        XCTAssertEqual(state.dockedCount, 0, "所属屏消失 → 取消停靠")
        let fallback = RestorePlanner.fallbackRect(size: CGSize(width: 800, height: 600), screens: [screen])
        XCTAssertTrue(transition.commands.contains(.restore(id: idA, frame: fallback, resize: false)))
        XCTAssertTrue(transition.notices.contains(.windowGone(title: "副屏窗口", reason: .screenLost)))
    }

    func testScreenGeometryChangeRepositionsCollapsedWindow() {
        var state = machine()
        _ = dockLeft(&state, id: idA)

        // 主屏可见区变矮（菜单栏/Dock 变化）。
        let resized = ScreenSpace(
            id: 1,
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1117),
            visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 900),
            scale: 2,
            isPrimary: true
        )
        let transition = state.handle(.screensChanged([resized]))
        XCTAssertTrue(transition.commands.isEmpty, "位置没变就不该重复写窗口")

        // 窗口 y 超出新可见区 → 夹取。
        var tall = machine()
        _ = tall.handle(.dock(id: idB, windowFrame: CGRect(x: 300, y: 800, width: 800, height: 600), title: "高窗", edge: .left, screens: [screen]))
        let moved = tall.handle(.screensChanged([resized]))
        guard case .move(_, let frame, _, _) = moved.commands.first else {
            return XCTFail("可见区变小后应重算位置")
        }
        XCTAssertEqual(frame.origin.y, 900 - 600, "夹到新可见区顶边")
    }

    // MARK: - 动画开启时

    func testAnimatedExpandProducesAnimatedMove() {
        var state = machine(preferences: DockPreferences(animationDuration: 180))
        _ = dockLeft(&state, id: idA)
        let transition = state.handle(.pointerTick(pointer: CGPoint(x: 5, y: 500), modifiers: []))
        XCTAssertEqual(transition.commands.first, .raise(id: idA), "先置顶")
        guard case .move(_, _, _, let animated) = transition.commands.dropFirst().first else {
            return XCTFail("应有移动命令")
        }
        XCTAssertTrue(animated, "配置了动画时长时应分帧过渡")
    }
}