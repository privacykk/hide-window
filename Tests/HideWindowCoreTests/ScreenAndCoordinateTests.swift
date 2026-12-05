import CoreGraphics
import XCTest

@testable import HideWindowCore

final class ScreenPickerTests: XCTestCase {

    private let primary = ScreenSpace(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055),
        scale: 2,
        isPrimary: true
    )

    private let secondary = ScreenSpace(
        id: 2,
        frame: CGRect(x: -1440, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: -1440, y: 0, width: 1440, height: 875),
        scale: 1,
        isPrimary: false
    )

    // M4 跨屏时判给重叠面积更大者
    func testStraddlingWindowPicksLargerOverlap() {
        let rect = CGRect(x: -300, y: 100, width: 600, height: 400) // 300 在左屏，300 在主屏
        XCTAssertEqual(ScreenPicker.pick(for: rect, among: [primary, secondary])?.id, 1)

        let rect2 = CGRect(x: -900, y: 100, width: 600, height: 400) // 540 在左屏，60 在主屏
        XCTAssertEqual(ScreenPicker.pick(for: rect2, among: [primary, secondary])?.id, 2)
    }

    // M5 完全在屏外时取最近
    func testOffscreenWindowPicksNearest() {
        let far = CGRect(x: 5000, y: 5000, width: 400, height: 300)
        XCTAssertEqual(ScreenPicker.pick(for: far, among: [primary, secondary])?.id, 1)
    }

    // M6 屏幕消失后的兜底
    func testFallbackPrefersPrimary() {
        XCTAssertEqual(ScreenPicker.fallback(in: [secondary, primary])?.id, 1)
        XCTAssertEqual(ScreenPicker.fallback(in: [secondary])?.id, 2)
    }

    func testEmptyScreenList() {
        XCTAssertNil(ScreenPicker.pick(for: .zero, among: []))
        XCTAssertNil(ScreenPicker.fallback(in: []))
    }
}

final class CoordinateConverterTests: XCTestCase {

    private let primaryMaxY: CGFloat = 1117
    private let height: CGFloat = 600

    // C1
    func testCocoaToAX() {
        XCTAssertEqual(CoordinateConverter.axY(fromCocoa: 200, windowHeight: height, primaryMaxY: primaryMaxY), 317, accuracy: 0.001)
    }

    // C2
    func testCocoaZeroBecomesBottomMargin() {
        XCTAssertEqual(CoordinateConverter.axY(fromCocoa: 0, windowHeight: height, primaryMaxY: primaryMaxY), 517, accuracy: 0.001)
    }

    // C3
    func testAXZeroIsTopEdge() {
        XCTAssertEqual(CoordinateConverter.cocoaY(fromAX: 0, windowHeight: height, primaryMaxY: primaryMaxY), 517, accuracy: 0.001)
    }

    // C4 互逆性
    func testRoundTrip() {
        for cocoaY in stride(from: CGFloat(0), through: 517, by: 37) {
            let ax = CoordinateConverter.axY(fromCocoa: cocoaY, windowHeight: height, primaryMaxY: primaryMaxY)
            let back = CoordinateConverter.cocoaY(fromAX: ax, windowHeight: height, primaryMaxY: primaryMaxY)
            XCTAssertEqual(back, cocoaY, accuracy: 0.001)
        }
    }

    func testRectRoundTrip() {
        let cocoa = CGRect(x: 120, y: 200, width: 800, height: 600)
        let ax = CoordinateConverter.axRect(fromCocoa: cocoa, primaryMaxY: primaryMaxY)
        XCTAssertEqual(ax.minY, 317, accuracy: 0.001)
        XCTAssertEqual(ax.height, 600, accuracy: 0.001)

        let back = CoordinateConverter.cocoaRect(fromAX: ax, primaryMaxY: primaryMaxY)
        XCTAssertEqual(back, cocoa)
    }
}