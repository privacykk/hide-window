import CoreGraphics
import Foundation
import XCTest

@testable import HideWindowCore

final class HoverResolverTests: XCTestCase {

    /// 可见区 (0, 0, 1920, 1055)，与 docs/04 §2 的基准一致。
    private let screen = ScreenSpace(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1117),
        visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055),
        scale: 2,
        isPrimary: true
    )

    private let windowSize = CGSize(width: 800, height: 600)

    private func leftItem(
        id: UUID = UUID(),
        y: CGFloat = 200,
        isExpanded: Bool = false,
        exposed: CGFloat = 15,
        isOnScreen: Bool = true
    ) -> HoverItem {
        let collapsed = CGRect(x: -800 + exposed, y: y, width: 800, height: 600)
        let expanded = CGRect(x: 0, y: y, width: 800, height: 600)
        let trigger = TriggerSolver.triggerRect(
            collapsed: collapsed,
            edge: .left,
            screen: screen,
            exposed: exposed,
            extend: 3
        )
        return HoverItem(
            id: id,
            screenID: screen.id,
            edge: .left,
            collapsedFrame: collapsed,
            expandedFrame: expanded,
            triggerRect: trigger,
            isExpanded: isExpanded,
            isOnScreen: isOnScreen
        )
    }

    private func rightItem(id: UUID = UUID(), y: CGFloat = 200) -> HoverItem {
        let collapsed = CGRect(x: 1905, y: y, width: 800, height: 600)
        let expanded = CGRect(x: 1920 - 800, y: y, width: 800, height: 600)
        let trigger = TriggerSolver.triggerRect(
            collapsed: collapsed,
            edge: .right,
            screen: screen,
            exposed: 15,
            extend: 3
        )
        return HoverItem(
            id: id,
            screenID: screen.id,
            edge: .right,
            collapsedFrame: collapsed,
            expandedFrame: expanded,
            triggerRect: trigger,
            isExpanded: false
        )
    }

    func testPointerInsideBandExpands() {
        let item = leftItem()
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 5, y: 500),
            modifiers: [],
            items: [item],
            preferences: .default
        )
        XCTAssertEqual(actions, [.expand(item.id)])
    }

    func testPointerInTriggerExtendAreaExpands() {
        let item = leftItem()
        // 条带 15pt + 延伸 3pt = 18pt；x = 17 落在延伸区里。
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 17, y: 500),
            modifiers: [],
            items: [item],
            preferences: .default
        )
        XCTAssertEqual(actions, [.expand(item.id)])
    }

    func testPointerOutsideBandDoesNothing() {
        let item = leftItem()
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 100, y: 500),
            modifiers: [],
            items: [item],
            preferences: .default
        )
        XCTAssertEqual(actions, [], "远离边缘不应触发")
    }

    func testExpandedWindowStaysOpenWhilePointerInside() {
        let item = leftItem(isExpanded: true)
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 400, y: 500),
            modifiers: [],
            items: [item],
            preferences: .default
        )
        XCTAssertEqual(actions, [])
    }

    func testExpandedWindowStaysOpenInsideSlackBand() {
        let item = leftItem(isExpanded: true)
        // 展开矩形右边界 x = 800，迟滞容差 6pt → x = 805 仍算在窗口里。
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 805, y: 500),
            modifiers: [],
            items: [item],
            preferences: .default
        )
        XCTAssertEqual(actions, [], "微小越界不应立刻收起（防抖动）")
    }

    func testExpandedWindowStaysOpenWhilePointerInBand() {
        let item = leftItem(isExpanded: true)
        // 关键回归用例：鼠标停在贴边条带里（就是刚触发展开的位置）不得收起。
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 5, y: 500),
            modifiers: [],
            items: [item],
            preferences: .default
        )
        XCTAssertEqual(actions, [])
    }

    func testExpandedWindowCollapsesWhenPointerLeaves() {
        let item = leftItem(isExpanded: true)
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 900, y: 500),
            modifiers: [],
            items: [item],
            preferences: .default
        )
        XCTAssertEqual(actions, [.collapse(item.id)])
    }

    func testExpandRequiresModifierWhenConfigured() {
        let item = leftItem()
        let prefs = DockPreferences(expandModifier: [.option])

        XCTAssertEqual(
            HoverResolver.actions(pointer: CGPoint(x: 5, y: 500), modifiers: [], items: [item], preferences: prefs),
            [],
            "未按 ⌥ 时划过不展开"
        )
        XCTAssertEqual(
            HoverResolver.actions(pointer: CGPoint(x: 5, y: 500), modifiers: [.option], items: [item], preferences: prefs),
            [.expand(item.id)]
        )
    }

    func testCollapseRequiresModifierWhenConfigured() {
        let item = leftItem(isExpanded: true)
        let prefs = DockPreferences(collapseModifier: [.control])
        let outside = CGPoint(x: 900, y: 500)

        XCTAssertEqual(
            HoverResolver.actions(pointer: outside, modifiers: [], items: [item], preferences: prefs),
            [],
            "未按 ⌃ 时保持展开"
        )
        XCTAssertEqual(
            HoverResolver.actions(pointer: outside, modifiers: [.control], items: [item], preferences: prefs),
            [.collapse(item.id)]
        )
    }

    func testExpandingSecondWindowCollapsesFirstOnSameScreen() {
        let first = leftItem(isExpanded: true)
        let second = rightItem()
        // 指针在右边缘触发区：应先收起左边，再展开右边（互斥不变式）。
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 1915, y: 500),
            modifiers: [],
            items: [first, second],
            preferences: .default
        )
        XCTAssertEqual(actions, [.collapse(first.id), .expand(second.id)])
    }

    func testNoCollapseWhenSameScreenAllowsMultipleExpanded() {
        // 构造"指针同时落在 A 的展开矩形里、又落在 B 的触发区里"的几何：
        // A 是贴左边的超宽窗口（展开后 x ∈ 0…1910），B 的触发区在右边缘 x ∈ 1905…1920。
        let pointer = CGPoint(x: 1915, y: 500)
        let wideA = HoverItem(
            id: UUID(),
            screenID: screen.id,
            edge: .left,
            collapsedFrame: CGRect(x: -1910 + 15, y: 200, width: 1910, height: 600),
            expandedFrame: CGRect(x: 0, y: 200, width: 1910, height: 600),
            triggerRect: CGRect(x: 0, y: 200, width: 18, height: 600),
            isExpanded: true
        )
        let rightB = HoverItem(
            id: UUID(),
            screenID: screen.id,
            edge: .right,
            collapsedFrame: CGRect(x: 1905, y: 200, width: 800, height: 600),
            expandedFrame: CGRect(x: 1120, y: 200, width: 800, height: 600),
            triggerRect: CGRect(x: 1902, y: 200, width: 18, height: 600),
            isExpanded: false
        )

        let exclusive = HoverResolver.actions(
            pointer: pointer,
            modifiers: [],
            items: [wideA, rightB],
            preferences: DockPreferences(maxExpandedPerScreen: 1)
        )
        XCTAssertEqual(exclusive, [.collapse(wideA.id), .expand(rightB.id)], "上限 1 时先收起 A 再展开 B")

        let coexist = HoverResolver.actions(
            pointer: pointer,
            modifiers: [],
            items: [wideA, rightB],
            preferences: DockPreferences(maxExpandedPerScreen: 2)
        )
        XCTAssertEqual(coexist, [.expand(rightB.id)], "上限 2 时允许并存，不应收起 A")
    }

    func testTieBetweenTwoBandsDoesNothing() {
        let upper = leftItem(y: 200)
        let lower = leftItem(y: 400)
        // 两条触发区在 y ∈ [400, 800] 重叠，y = 600 到两个中心距离都是 100。
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 5, y: 600),
            modifiers: [],
            items: [upper, lower],
            preferences: .default
        )
        XCTAssertEqual(actions, [], "距离相同不动作（docs/01 §4.4）")
    }

    func testNearestBandWinsWhenOverlapping() {
        let upper = leftItem(y: 200)
        let lower = leftItem(y: 400)
        // y = 450 到 upper 中心 (500) 距离 50，到 lower 中心 (700) 距离 250。
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 5, y: 450),
            modifiers: [],
            items: [upper, lower],
            preferences: .default
        )
        XCTAssertEqual(actions, [.expand(upper.id)])
    }

    // MARK: - Space 可见性（B6 近似实现）

    func testOffscreenWindowDoesNotExpand() {
        let item = leftItem(isOnScreen: false)
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 5, y: 500),
            modifiers: [],
            items: [item],
            preferences: .default
        )
        XCTAssertEqual(actions, [], "别的 Space / 被隐藏的窗口不能被「鼠标划过」唤醒展开")
    }

    func testOffscreenExpandedWindowCollapsesEvenWithCollapseModifier() {
        // 「收起修饰键」不该挡住"看不见了就收起"这条不变式（否则切到别的 Space 会留下展开态）。
        let item = leftItem(isExpanded: true, isOnScreen: false)
        let preferences = DockPreferences(collapseModifier: .command)
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 400, y: 500),
            modifiers: [],
            items: [item],
            preferences: preferences
        )
        XCTAssertEqual(actions, [.collapse(item.id)])
    }

    func testOffscreenExpandedWindowCollapses() {
        let item = leftItem(isExpanded: true, isOnScreen: false)
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 400, y: 500),
            modifiers: [],
            items: [item],
            preferences: .default
        )
        XCTAssertEqual(actions, [.collapse(item.id)], "看不见的展开态要收起来")
    }

    func testOffscreenWindowDoesNotBlockVisibleSibling() {
        // 两条窗口的触发区重叠时，不可见那条不参与命中，可见那条正常展开。
        let hidden = leftItem(y: 400, isOnScreen: false)
        let visible = leftItem(y: 200, isOnScreen: true)
        let actions = HoverResolver.actions(
            pointer: CGPoint(x: 5, y: 450),
            modifiers: [],
            items: [hidden, visible],
            preferences: .default
        )
        XCTAssertEqual(actions, [.expand(visible.id)])
    }

    func testEmptyItemsStayIdle() {
        XCTAssertEqual(
            HoverResolver.actions(pointer: .zero, modifiers: [], items: [], preferences: .default),
            []
        )
    }
}