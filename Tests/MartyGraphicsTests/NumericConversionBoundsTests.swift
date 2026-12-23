// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest
@testable import MartyGraphics

/// Finite numbers that a public entry point accepts but that no `Int` or closed range can hold: each is refused with a
/// reason (or clamped by a getter that cannot fail), never a runtime trap.
final class NumericConversionBoundsTests: LessonTestCase {
    private func rotation() throws -> MGScene {
        try XCTUnwrap(try LessonFixture.through(beat: 3).state?.scene)
    }

    /// A range narrower than the smallest step (1e-6) holds no slider: `1e-6...(max - min)` is not a range.
    func testASliderRangeBelowTheSmallestStepIsRefused() throws {
        func bind(_ min: String, _ max: String, _ step: String) throws -> String? {
            var s = try LessonFixture.through(beat: 3)
            let control = #"{"id":"fine","k":"slider","param":"angle","min":\#(min),"max":\#(max),"step":\#(step),"label":"Fine"}"#
            return s.apply(LessonFixture.json(#"{"op":"bind","control":\#(control)}"#)).failureReason
        }
        XCTAssertEqual(try bind("0", "0.0000005", "0.000001"), "control.range")
        XCTAssertNil(try bind("0", "0.000001", "0.000001"), "exactly one smallest step fits")
        XCTAssertEqual(try bind("0", "0.000001", "0.000002"), "control.step")
    }

    func testAKeyframeCountBeyondTheCapIsRefusedBeforeConversion() throws {
        let start = try rotation()
        let from = try XCTUnwrap(try MGTween.keyframes(start, param: "angle", to: 0).get().last)
        for step in [1e-30, 1e-12, 1e-320] {
            guard case .failure(let e) = MGTween.keyframes(from, param: "angle", to: 1e-10, maxStep: step) else {
                XCTFail("step \(step) gave frames"); continue
            }
            XCTAssertEqual(e.reason, "animate.to", "step \(step)")
        }
        XCTAssertEqual(try MGTween.keyframes(from, param: "angle", to: 360).get().count, MGTween.maxFrames)
        XCTAssertEqual(try MGTween.keyframes(from, param: "angle", to: 1e-10, maxStep: 1e-10 / 72).get().count, MGTween.maxFrames)
    }

    func testLoopOptionsBeyondIntAreRefused() throws {
        let doc = try XCTUnwrap(try MGSolidLibrary.builtIn.instantiate("spurPair", with: [:]).get())
        func refusal(_ change: (inout MGSolidLoop.Options) -> Void) -> MGSolidLoop.Refusal.Reason? {
            var options = MGSolidLoop.Options()
            change(&options)
            if case .failure(let r) = MGSolidLoop.plan(doc, fps: 30, options: options) { return r.reason }
            return nil
        }
        XCTAssertNil(refusal { _ in })
        XCTAssertEqual(refusal { $0.targetTurns = 1e20 }, .period)
        XCTAssertEqual(refusal { $0.targetTurns = .greatestFiniteMagnitude }, .period)
        XCTAssertEqual(refusal { $0.frameMultiple = .max }, .frames)
        XCTAssertNil(refusal { $0.frameMultiple = 1800 }, "60 s at 30 fps is one multiple of 1800")
        XCTAssertEqual(refusal { $0.frameMultiple = 1801 }, .frames)
    }

    func testAKeyFrameIntervalBeyondIntIsAProblem() {
        var preset = MGExportPreset.lesson
        preset.keyframeSeconds = 1e18
        XCTAssertEqual(preset.problems, ["keyframes"])
        XCTAssertEqual(preset.keyframeInterval, .max)
        preset.keyframeSeconds = .nan
        XCTAssertEqual(preset.problems, ["keyframes"])
        XCTAssertEqual(preset.keyframeInterval, 1)
        preset.keyframeSeconds = 1e-9
        XCTAssertEqual(preset.problems, [])
        XCTAssertEqual(preset.keyframeInterval, 1)
    }
}
