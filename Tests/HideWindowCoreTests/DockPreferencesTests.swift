import CoreGraphics
import Foundation
import XCTest

@testable import HideWindowCore

final class DockPreferencesTests: XCTestCase {

    func testDefaultsMatchSchema() {
        let prefs = DockPreferences.default
        XCTAssertTrue(prefs.enabled)
        XCTAssertEqual(prefs.exposed(for: .left), 15, "docs/05：左右 15pt")
        XCTAssertEqual(prefs.exposed(for: .right), 15)
        XCTAssertEqual(prefs.exposed(for: .top), 8, "docs/05：上下 8pt")
        XCTAssertEqual(prefs.exposed(for: .bottom), 8)
        XCTAssertEqual(prefs.triggerExtend, 3)
        XCTAssertEqual(prefs.animationDuration, 180, "docs/05：动画 180ms")
        XCTAssertEqual(prefs.maxExpandedPerScreen, 1)
        XCTAssertEqual(prefs.pollingFPS, 60)
        XCTAssertEqual(prefs.revealZOrder, .activateWhenObscured, "docs/05：默认只在被遮挡时激活目标应用")
        XCTAssertTrue(prefs.expandModifier.isNeutral)
        XCTAssertTrue(prefs.collapseModifier.isNeutral)
        XCTAssertEqual(prefs.animationInterval, 0.18, accuracy: 1e-9)
    }

    func testExposedWidthIsClampedToRange() {
        XCTAssertEqual(DockPreferences(exposedLeft: 999).exposed(for: .left), 200, "上限 200")
        XCTAssertEqual(DockPreferences(exposedLeft: -10).exposed(for: .left), 0, "下限 0")
        XCTAssertEqual(DockPreferences(exposedTop: .nan).exposed(for: .top), 0, "NaN 退回下限")
    }

    func testTriggerExtendIsClampedToRange() {
        XCTAssertEqual(DockPreferences(triggerExtend: 0).triggerExtend, 1, "范围 1…20")
        XCTAssertEqual(DockPreferences(triggerExtend: 100).triggerExtend, 20)
    }

    func testAnimationDurationIsClampedToRange() {
        XCTAssertEqual(DockPreferences(animationDuration: -5).animationDuration, 0)
        XCTAssertEqual(DockPreferences(animationDuration: 5000).animationDuration, 600)
    }

    func testMaxExpandedPerScreenIsClampedToRange() {
        XCTAssertEqual(DockPreferences(maxExpandedPerScreen: 0).maxExpandedPerScreen, 1)
        XCTAssertEqual(DockPreferences(maxExpandedPerScreen: 9).maxExpandedPerScreen, 3)
    }

    func testPollingFPSSnapsToAllowedOptions() {
        XCTAssertEqual(DockPreferences(pollingFPS: 24).pollingFPS, 30, "最接近的合法值")
        XCTAssertEqual(DockPreferences(pollingFPS: 120).pollingFPS, 60)
        XCTAssertEqual(DockPreferences(pollingFPS: 1).pollingFPS, 15)
    }

    func testModifierMaskNormalization() {
        let mask = ModifierMask(rawValue: 0b1101)
        XCTAssertEqual(mask.normalized(), mask, "只保留 shift/control/option/command")
        XCTAssertEqual(ModifierMask.command.symbolDescription, "⌘")
        XCTAssertEqual([ModifierMask.control, .option, .shift, .command].reduce(ModifierMask([])) { $0.union($1) }
            .symbolDescription, "⌃⌥⇧⌘")
    }

    func testModifierSatisfaction() {
        let required: ModifierMask = [.command, .shift]
        XCTAssertTrue(required.isSatisfied(by: [.command, .shift]))
        XCTAssertTrue(required.isSatisfied(by: [.command, .shift, .option]), "多按了别的键也算满足")
        XCTAssertFalse(required.isSatisfied(by: [.command]))
        XCTAssertTrue(ModifierMask([]).isSatisfied(by: []), "空掩码永远满足")
    }

    func testLoadFromUserDefaultsClampsAndReports() {
        let suiteName = "DockPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(999, forKey: DockPreferences.Key.exposedLeft)
        defaults.set(12, forKey: DockPreferences.Key.triggerExtend)
        defaults.set(50, forKey: DockPreferences.Key.pollingFPS)
        defaults.set(false, forKey: DockPreferences.Key.enabled)

        var clampedKeys: [String] = []
        let prefs = DockPreferences.load(from: defaults) { key, _, _ in
            clampedKeys.append(key)
        }

        XCTAssertEqual(prefs.exposed(for: .left), 200)
        XCTAssertEqual(prefs.triggerExtend, 12)
        XCTAssertEqual(prefs.pollingFPS, 60, "50 → 最接近的 60")
        XCTAssertFalse(prefs.enabled)
        XCTAssertEqual(Set(clampedKeys), [DockPreferences.Key.exposedLeft, DockPreferences.Key.pollingFPS])
    }

    // MARK: - 置顶方式（hw.reveal.zOrder）

    func testRevealZOrderLoadsValidValues() {
        let suiteName = "DockPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(0, forKey: DockPreferences.Key.revealZOrder)
        XCTAssertEqual(DockPreferences.load(from: defaults).revealZOrder, .raiseOnly)

        defaults.set(2, forKey: DockPreferences.Key.revealZOrder)
        XCTAssertEqual(DockPreferences.load(from: defaults).revealZOrder, .alwaysActivate)
    }

    func testRevealZOrderFallsBackToDefaultAndReportsClamp() {
        let suiteName = "DockPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(7, forKey: DockPreferences.Key.revealZOrder)
        var clampedKeys: [String] = []
        let prefs = DockPreferences.load(from: defaults) { key, _, _ in
            clampedKeys.append(key)
        }
        XCTAssertEqual(prefs.revealZOrder, .activateWhenObscured, "手改 plist 写坏了也不能让主流程出错")
        XCTAssertEqual(clampedKeys, [DockPreferences.Key.revealZOrder])
    }
}