// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class LottieIllustrationTests: XCTestCase {
    func testFixedValuesAcceptNumbersAndPairs() throws {
        XCTAssertEqual(try property(#"{"a":0,"k":7}"#).number(at: 30), 7)
        XCTAssertEqual(try property(#"{"a":0,"k":[3,4]}"#).point(at: 30), CGPoint(x: 3, y: 4))
    }

    func testKeyframesHoldEaseAndOvershoot() throws {
        let linear = try property(keyframes(leaving: "[0],\"y\":[0]", arriving: "[1],\"y\":[1]"))

        XCTAssertEqual(linear.number(at: 0), 10)
        XCTAssertEqual(linear.number(at: 9.9), 10)
        XCTAssertEqual(linear.number(at: 15), 20, accuracy: 0.01)
        XCTAssertEqual(linear.number(at: 20), 30)
        XCTAssertEqual(linear.number(at: 500), 30)

        let overshooting = try property(keyframes(leaving: "[0.34],\"y\":[1.5]", arriving: "[0.64],\"y\":[1]"))

        XCTAssertGreaterThan(overshooting.number(at: 16), 30)
    }

    func testUnsupportedShapesFailToDecode() {
        let file = """
        {"fr":60,"op":60,"w":10,"h":10,"markers":[],"layers":[{"ty":4,"ks":\(Self.stillTransform),
        "shapes":[{"ty":"gs"}]}]}
        """

        XCTAssertThrowsError(try JSONDecoder().decode(LottieIllustration.self, from: Data(file.utf8)))
    }

    private static let stillTransform = """
    {"a":{"a":0,"k":[0,0]},"p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"o":{"a":0,"k":100}}
    """

    private func property(_ json: String) throws -> LottieProperty {
        try JSONDecoder().decode(LottieProperty.self, from: Data(json.utf8))
    }

    private func keyframes(leaving: String, arriving: String) -> String {
        """
        {"a":1,"k":[{"t":0,"s":[10],"h":1},
        {"t":10,"s":[10],"o":{"x":\(leaving)},"i":{"x":\(arriving)}},{"t":20,"s":[30],"h":1}]}
        """
    }
}
