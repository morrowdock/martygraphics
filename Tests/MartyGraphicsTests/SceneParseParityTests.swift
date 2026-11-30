// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest

final class SceneParseParityTests: XCTestCase {
    private struct Fixture: Decodable {
        struct ExpectedDifference: Decodable {
            let swiftReason: String?
            let why: String
        }

        let file: String
        let reason: String?
        let expectedDifference: ExpectedDifference?
    }

    func testSharedSceneParseFixtures() throws {
        let source = URL(fileURLWithPath: #filePath)
        let tests = source.deletingLastPathComponent().deletingLastPathComponent()
        let root = tests.deletingLastPathComponent()
        let fixtures = root.appendingPathComponent("docs/fixtures/scene-parse-parity")
        let manifest = fixtures.appendingPathComponent("expectations.json")
        let manifestBytes = try Data(contentsOf: manifest)
        let cases = try JSONDecoder().decode([Fixture].self, from: manifestBytes)

        for fixture in cases {
            let file = fixtures.appendingPathComponent(fixture.file)
            let bytes = try Data(contentsOf: file)
            let actual = MGRegression.reason(data: bytes)
            if let difference = fixture.expectedDifference {
                XCTAssertNotEqual(fixture.reason, difference.swiftReason, fixture.file)
                XCTAssertEqual(actual, difference.swiftReason, difference.why)
            } else {
                XCTAssertEqual(actual, fixture.reason, fixture.file)
            }
        }
    }
}
