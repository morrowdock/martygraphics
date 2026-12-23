// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest
@testable import MartyGraphics

/// The gear-mesh solver's refusals of ordinary authoring mistakes, one small scene per reason, and gear trains with
/// non-trivial ratios and an authored phase that compile and still mesh when the compiled motion is replayed.
/// Each refusal pins the reason code, the part it names and the catalog meaning (the repository pins no other message).
final class SolidGearRefusalTests: XCTestCase {
    func compile(_ s: String) -> Result<MGSolidDocument, MGSolidIssue> { MGSolidParser.document(data: Data(s.utf8)) }
    func doc(_ parts: String, _ constraints: String = mesh) -> String {
        "{\"v\": 1, \"kind\": \"assembly\", \"parts\": [\(parts)], \"constraints\": [\(constraints)]}"
    }
    func gear(_ z: Int) -> String { "{\"gear\": {\"teeth\": \(z), \"module\": 2, \"width\": 8}}" }
    static let mesh = "{\"gearMesh\": {\"a\": \"pinion\", \"b\": \"wheel\"}}"
    let spin = "\"joint\": {\"revolute\": [0, 0, 1]}"
    /// A 15-tooth pinion at the origin; the wheel goes 45 mm away (standard centre distance for 15 + 30 teeth, module 2).
    var pinion: String { "{\"id\": \"pinion\", \"shape\": \(gear(15)), \(spin), \"drive\": {\"input\": 1}}" }

    func assertRefusal(_ s: String, _ reason: String, part: String, _ meaning: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        guard case .failure(let e) = compile(s) else { return XCTFail("compiled; expected \(reason)", file: file, line: line) }
        XCTAssertEqual(e.reason, reason, file: file, line: line)
        XCTAssertEqual(e.part, part, file: file, line: line)
        XCTAssertEqual(MGSolidReasons.lookup(reason)?.pattern, reason, file: file, line: line)
        XCTAssertEqual(MGSolidReasons.lookup(reason)?.meaning, meaning, file: file, line: line)
    }

    /// The control scene: the same pinion and wheel compile, so each refusal below comes from its one edit.
    func testControlPairCompiles() throws {
        let d = try compile(doc("\(pinion), {\"id\": \"wheel\", \"at\": [45, 0, 0], \"shape\": \(gear(30)), \(spin)}")).get()
        XCTAssertEqual(d.ratios["wheel"]!, -0.5, accuracy: 1e-12)
    }

    /// The wheel is drawn as a plain shaft: there are no teeth to mesh.
    func testMeshWithAShaftIsRefused() {
        assertRefusal(doc("\(pinion), {\"id\": \"wheel\", \"at\": [45, 0, 0], \"shape\": {\"shaft\": {\"radius\": 3, \"length\": 8}}, \(spin)}"),
                      "constraint.gearMesh.gear", part: "wheel", "A meshed part has no `gear` or `ringGear` shape.")
    }

    /// The wheel is turned a quarter turn about X, so its axis crosses the pinion's (a spur pair needs parallel axes).
    func testCrossedAxesAreRefused() {
        assertRefusal(doc("\(pinion), {\"id\": \"wheel\", \"at\": [45, 0, 0], \"rot\": [1, 0, 0, 90], \"shape\": \(gear(30)), \(spin)}"),
                      "constraint.gearMesh.axis", part: "wheel", "The two gear axes are not parallel.")
    }

    /// A fast input into a 2:1 step-up: the wheel drives at 600 per input radian, so the pinion would turn at 1200.
    func testStepUpBeyondTheRatioBoundIsRefused() {
        let pinion = "{\"id\": \"pinion\", \"shape\": \(gear(15)), \(spin)}"
        let wheel = "{\"id\": \"wheel\", \"at\": [45, 0, 0], \"shape\": \(gear(30)), \(spin), \"drive\": {\"input\": 600}}"
        assertRefusal(doc("\(pinion), \(wheel)"), "constraint.ratio", part: "pinion",
                      "A solved joint ratio exceeds 1000 per input radian.")
        // At 400 the pinion turns at 800, inside the bound.
        let slower = wheel.replacingOccurrences(of: "600", with: "400")
        XCTAssertEqual(try compile(doc("\(pinion), \(slower)")).get().ratios["pinion"]!, -800, accuracy: 1e-9)
    }

    /// The wheel is meshed with the pinion and also given its own `follow` drive: two things would turn one joint.
    func testOwnDriveOnAMeshedGearIsRefused() {
        let wheel = "{\"id\": \"wheel\", \"at\": [45, 0, 0], \"shape\": \(gear(30)), \(spin), \"drive\": {\"follow\": {\"source\": \"pinion\", \"ratio\": -0.5}}}"
        assertRefusal(doc("\(pinion), \(wheel)"), "constraint.conflict.drive", part: "wheel",
                      "A part that the mesh solve moves also has its own drive.")
    }

    /// A placement slip: the pinion's gear shape sits 0.0000009 mm off its joint axis along X (inside the 1e-6 mm
    /// joint tolerance) and the wheel is at x = 45.0400008 mm. At rest the centre distance is 45.0399999 mm, inside the
    /// 0.02-module (0.04 mm) tolerance of the standard 45 mm. Turning the pinion swings its offset centre round the axis,
    /// so at the 1.7 rad replay sample the distance is about 45.0400009 mm and the mesh breaks in the compiled motion.
    func testOffAxisGearThatDriftsOutOfToleranceInMotionIsRefused() {
        let pinion = "{\"id\": \"pinion\", \"shape\": {\"gear\": {\"teeth\": 15, \"module\": 2, \"width\": 8, \"at\": [0.0000009, 0, 0]}}, \(spin), \"drive\": {\"input\": 1}}"
        let wheel = "{\"id\": \"wheel\", \"at\": [45.0400008, 0, 0], \"shape\": \(gear(30)), \(spin)}"
        assertRefusal(doc("\(pinion), \(wheel)"), "constraint.gearMesh.motion", part: "wheel",
                      "Replaying the compiled motion breaks a mesh (axis, centre distance, tooth phase or tooth ratio).")
    }

    /// An idler train 18 → 27 → 12 with an input scale of 0.75 and an authored phase on the input gear: the solve gives
    /// the idler −0.5 and the output +1.125, and the compile-time replay (five inputs, every mesh) accepts the motion.
    /// The residuals and the tooth sweep confirm it independently at other inputs.
    func testIdlerTrainWithPhaseAndScaledInputMeshes() throws {
        let d = try compile(doc("""
            {"id": "input", "shape": \(gear(18)), \(spin), "drive": {"input": 0.75}, "phase": 0.1},
            {"id": "idler", "at": [45, 0, 0], "shape": \(gear(27)), \(spin)},
            {"id": "output", "at": [45, 39, 0], "shape": \(gear(12)), \(spin)}
            """, "{\"gearMesh\": {\"a\": \"input\", \"b\": \"idler\"}}, {\"gearMesh\": {\"a\": \"idler\", \"b\": \"output\"}}")).get()
        XCTAssertEqual(d.ratios["idler"]!, -0.5, accuracy: 1e-12)
        XCTAssertEqual(d.ratios["output"]!, 1.125, accuracy: 1e-12)
        XCTAssertEqual(d.motionSources["idler"], "gearMesh")
        XCTAssertEqual(d.motionSources["output"], "gearMesh")
        for s in [0.0, 0.37, 2.9, -11.4] {
            for r in d.assembly.gearResiduals(MGPoseParameters(input: s)) { XCTAssertEqual(r, 0, accuracy: 1e-9) }
        }
        let report = MGSolidChecks.gearMeshes(d, samples: 48)
        XCTAssertEqual(report.pairs, 2)
        XCTAssertLessThan(report.maxPenetration, 1e-6)
        XCTAssertLessThan(report.minClearance, 0.3)
    }

    /// A compound reduction with an authored phase on the input: 20 → 50, then a jointless 16-tooth gear on the 50's
    /// shaft drives a 40. The output turns at 4/25 of the input and in the input's direction.
    func testCompoundReductionWithPhaseMeshes() throws {
        let d = try compile(doc("""
            {"id": "a", "shape": \(gear(20)), \(spin), "drive": {"input": 1}, "phase": 0.2},
            {"id": "b", "at": [70, 0, 0], "shape": \(gear(50)), \(spin)},
            {"id": "c", "parent": "b", "at": [0, 0, 10], "shape": \(gear(16))},
            {"id": "d", "at": [70, 56, 10], "shape": \(gear(40)), \(spin)}
            """, "{\"gearMesh\": {\"a\": \"a\", \"b\": \"b\"}}, {\"gearMesh\": {\"a\": \"c\", \"b\": \"d\"}}")).get()
        XCTAssertEqual(d.ratios["b"]!, -0.4, accuracy: 1e-12)
        XCTAssertEqual(d.ratios["d"]!, 0.16, accuracy: 1e-12)
        for s in [0.0, 0.37, 1.3, -7.75] {
            for r in d.assembly.gearResiduals(MGPoseParameters(input: s)) { XCTAssertEqual(r, 0, accuracy: 1e-9) }
        }
        let report = MGSolidChecks.gearMeshes(d, samples: 48)
        XCTAssertEqual(report.pairs, 2)
        XCTAssertLessThan(report.maxPenetration, 1e-6)
        XCTAssertLessThan(report.minClearance, 0.3)
    }

    /// Two 24-tooth gears (module 1, backlash 0.004) 23.981 mm apart: inside the 0.02-module distance tolerance, but the
    /// flanks overlap by more than 0.01 module. The sweep must use the real spacing, not the standard 24 mm.
    func testTightSpacingIsSweptAtItsRealCentreDistance() throws {
        let shape = "{\"gear\": {\"teeth\": 24, \"module\": 1, \"width\": 8, \"pressureAngle\": 20, \"backlash\": 0.004}}"
        let first = "{\"id\": \"pinion\", \"shape\": \(shape), \(spin), \"drive\": {\"input\": 1}}"
        func wheel(_ id: String, _ x: Double) -> String { "{\"id\": \"\(id)\", \"at\": [\(x), 0, 0], \"shape\": \(shape), \(spin)}" }
        let meaning = "The tooth outlines overlap by more than 0.01 module over one pitch (undercut or too small a tooth difference)."
        assertRefusal(doc("\(first), \(wheel("wheel", 23.981))"), "constraint.gearMesh.interference", part: "wheel", meaning)
        // The same gears at the standard distance pass, and do not vouch for a tighter pair in the same document.
        let standard = try compile(doc("\(first), \(wheel("wheel", 24))")).get()
        assertRefusal(doc("\(first), \(wheel("wheel", 24)), \(wheel("tight", -23.981))",
                          Self.mesh + ", {\"gearMesh\": {\"a\": \"pinion\", \"b\": \"tight\"}}"),
                      "constraint.gearMesh.interference", part: "tight", meaning)
        XCTAssertNoThrow(try compile(doc("\(first), \(wheel("wheel", 24.019))")).get(), "a wider pair only gains clearance")
        let a = try XCTUnwrap(standard.gears["pinion"]), b = try XCTUnwrap(standard.gears["wheel"])
        XCTAssertEqual(MGSolidChecks.pairInterference(a, b, samples: 384, centreDistance: 23.981), 0.01633, accuracy: 1e-4)
        XCTAssertGreaterThan(MGSolidChecks.pairInterference(a, b, centreDistance: 23.981), MGSolidLimits.toothOverlap, "the default sweep sees it")
        XCTAssertLessThan(MGSolidChecks.pairInterference(a, b, samples: 384), 0, "no overlap at the standard distance")
    }

    /// With backlash 0.005 the same tight pair overlaps by 0.0107 mm, but 16 samples a pitch see only 0.0090: a pair near
    /// the limit gets a dense sweep.
    func testAPairNearTheOverlapLimitIsSweptDensely() throws {
        func tight(_ x: Double, backlash: Double) -> String {
            let shape = "{\"gear\": {\"teeth\": 24, \"module\": 1, \"width\": 8, \"pressureAngle\": 20, \"backlash\": \(backlash)}}"
            return doc("{\"id\": \"pinion\", \"shape\": \(shape), \(spin), \"drive\": {\"input\": 1}}, {\"id\": \"wheel\", \"at\": [\(x), 0, 0], \"shape\": \(shape), \(spin)}")
        }
        var refused: String?
        if case .failure(let e) = compile(tight(23.981, backlash: 0.005)) { refused = e.reason }
        XCTAssertEqual(refused, "constraint.gearMesh.interference")
        let d = try compile(tight(24, backlash: 0.005)).get()
        XCTAssertNoThrow(try compile(tight(23.981, backlash: 0.006)).get(), "a little more backlash fits")
        let a = try XCTUnwrap(d.gears["pinion"]), b = try XCTUnwrap(d.gears["wheel"])
        XCTAssertLessThan(MGSolidChecks.pairInterference(a, b, samples: 16, centreDistance: 23.981), MGSolidLimits.toothOverlap)
        XCTAssertGreaterThan(MGSolidChecks.pairInterference(a, b, samples: 384, centreDistance: 23.981), MGSolidLimits.toothOverlap)
        for bad in [Double.nan, .infinity, -.infinity, 0, -24] {
            XCTAssertEqual(MGSolidChecks.pairInterference(a, b, centreDistance: bad), .infinity, "\(bad)")
        }
    }

    /// 12 and 15 teeth (23 degrees, backlash 0.001) at 13.496 mm: the overlap peaks at 0.010865 mm between the samples of
    /// an even 384-sample sweep, which reads 0.009841. The peak itself decides, not the samples beside it.
    func testAnOverlapPeakBetweenSamplesIsRefused() throws {
        func pair(_ x: Double, backlash: Double = 0.001) -> String {
            func shape(_ z: Int) -> String {
                "{\"gear\": {\"teeth\": \(z), \"module\": 1, \"width\": 8, \"pressureAngle\": 23, \"backlash\": \(backlash)}}"
            }
            return doc("{\"id\": \"pinion\", \"shape\": \(shape(12)), \(spin), \"drive\": {\"input\": 1}}, {\"id\": \"wheel\", \"at\": [\(x), 0, 0], \"shape\": \(shape(15)), \(spin)}")
        }
        var refused: String?
        if case .failure(let e) = compile(pair(13.496)) { refused = e.reason }
        XCTAssertEqual(refused, "constraint.gearMesh.interference")
        let d = try compile(pair(13.5)).get()
        let a = try XCTUnwrap(d.gears["pinion"]), b = try XCTUnwrap(d.gears["wheel"])
        func sweep(_ n: Int) -> Double { MGSolidChecks.pairInterference(a, b, samples: n, centreDistance: 13.496) }
        XCTAssertEqual(sweep(384), 0.009841, accuracy: 1e-6)
        XCTAssertEqual(sweep(768), 0.010779, accuracy: 1e-6)
        // The refined peak is 0.010865 mm: the answer changes there, although no even sweep above reaches it.
        XCTAssertTrue(MGSolidChecks.pairOverlaps(a, b, centreDistance: 13.496, limit: 0.010864))
        XCTAssertFalse(MGSolidChecks.pairOverlaps(a, b, centreDistance: 13.496, limit: 0.010866))
    }

    /// A ring and a gear of equal teeth on one axis (a spline) have a standard centre distance of 0 and still compile.
    func testAConcentricRingAndGearStillCompile() {
        let ring = "{\"id\": \"pinion\", \"shape\": {\"ringGear\": {\"teeth\": 40, \"module\": 2, \"width\": 8, \"outer\": 50}}}"
        XCTAssertNoThrow(try compile(doc("\(ring), {\"id\": \"wheel\", \"shape\": \(gear(40)), \(spin)}")).get())
    }
}
