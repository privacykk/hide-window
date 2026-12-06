import CoreGraphics
import Foundation
import XCTest

@testable import HideWindowCore

final class AnimationPlannerTests: XCTestCase {

    private let from = CGRect(x: -785, y: 200, width: 800, height: 600)
    private let to = CGRect(x: 0, y: 200, width: 800, height: 600)

    func testProgressEndpoints() {
        XCTAssertEqual(AnimationPlanner.progress(elapsed: 0, duration: 0.18), 0, accuracy: 1e-9)
        XCTAssertEqual(AnimationPlanner.progress(elapsed: 0.18, duration: 0.18), 1, accuracy: 1e-9)
        XCTAssertEqual(AnimationPlanner.progress(elapsed: 1, duration: 0.18), 1, accuracy: 1e-9, "超时夹到 1")
        XCTAssertEqual(AnimationPlanner.progress(elapsed: 0, duration: 0), 1, "时长 0 视为瞬时")
    }

    func testProgressIsMonotonic() {
        var last = -1.0
        for step in 0...10 {
            let progress = AnimationPlanner.progress(elapsed: 0.018 * Double(step), duration: 0.18)
            XCTAssertGreaterThanOrEqual(progress, last)
            last = progress
        }
    }

    func testFrameEndpointsAreExact() {
        XCTAssertEqual(AnimationPlanner.frame(from: from, to: to, progress: 0), from)
        XCTAssertEqual(AnimationPlanner.frame(from: from, to: to, progress: 1), to)
        XCTAssertEqual(
            AnimationPlanner.frame(from: from, to: to, elapsed: 0, duration: 0.18),
            from
        )
        XCTAssertEqual(
            AnimationPlanner.frame(from: from, to: to, elapsed: 0.18, duration: 0.18),
            to
        )
    }

    func testFrameMidpointIsBetweenEndpoints() {
        let middle = AnimationPlanner.frame(from: from, to: to, elapsed: 0.09, duration: 0.18)
        XCTAssertEqual(middle.origin.x, -392.5, accuracy: 0.001, "(-785 + 0) / 2")
        XCTAssertEqual(middle.origin.y, 200, accuracy: 0.001, "纵向不变")
        XCTAssertEqual(middle.size, from.size, "尺寸不变")
    }

    func testFrameCountRespectsCap() {
        XCTAssertEqual(AnimationPlanner.frameCount(duration: 0, fps: 60), 0, "时长 0 不逐帧写")
        XCTAssertEqual(AnimationPlanner.frameCount(duration: 0.18, fps: 60), 11, "ceil(0.18 * 60)")
        XCTAssertEqual(AnimationPlanner.frameCount(duration: 5, fps: 60), AnimationPlanner.maximumFrameCount)
        XCTAssertEqual(AnimationPlanner.frameCount(duration: 0.18, fps: 0), 0)
    }

    func testIsFinished() {
        XCTAssertFalse(AnimationPlanner.isFinished(elapsed: 0.1, duration: 0.18))
        XCTAssertTrue(AnimationPlanner.isFinished(elapsed: 0.18, duration: 0.18))
        XCTAssertTrue(AnimationPlanner.isFinished(elapsed: 0, duration: 0))
    }

    func testFrameInterpolatesSizeTooWhenNeeded() {
        let small = CGRect(x: 0, y: 0, width: 100, height: 100)
        let large = CGRect(x: 100, y: 100, width: 300, height: 300)
        let middle = AnimationPlanner.frame(from: small, to: large, progress: 0.5)
        XCTAssertEqual(middle.size.width, 200, accuracy: 0.001)
        XCTAssertEqual(middle.size.height, 200, accuracy: 0.001)
    }
}