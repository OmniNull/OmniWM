// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import OmniWMShellCore
import QuartzCore
import XCTest

@MainActor
final class ShellPathTests: XCTestCase {
    private func bounds(_ d: String, file: StaticString = #filePath, line: UInt = #line) throws -> CGRect {
        let data = try XCTUnwrap(ShellPath.parse(d), file: file, line: line)
        return data.path(fitting: nil, into: .zero).boundingBoxOfPath
    }

    private enum FittedPointRounding {
        static let arcFromEndPoints = 78
        static let viewBoxFit = 12
        static let interpolation = 32
        static let ellipsePoint = 19
        static let expectation = 7
        static let operations = 2 * arcFromEndPoints + viewBoxFit + interpolation + ellipsePoint + expectation
    }

    private func assertRect(_ rect: CGRect, _ expected: CGRect, line: UInt = #line) {
        let handleAngle = CGFloat.pi / 8
        let arcBound = expected.width / 27 * pow(sin(handleAngle), 6) / pow(cos(handleAngle), 2)
        XCTAssertEqual(rect.minX, expected.minX, accuracy: arcBound, line: line)
        XCTAssertEqual(rect.minY, expected.minY, accuracy: arcBound, line: line)
        XCTAssertEqual(rect.width, expected.width, accuracy: 2 * arcBound, line: line)
        XCTAssertEqual(rect.height, expected.height, accuracy: 2 * arcBound, line: line)
    }

    func testPathDataParsesEveryCommandAbsoluteAndRelative() throws {
        XCTAssertEqual(ShellPath.parse("M0 0 L10 0 L10 10 Z")?.elements, [
            .move(.zero), .line(CGPoint(x: 10, y: 0)), .line(CGPoint(x: 10, y: 10)), .close
        ])
        XCTAssertEqual(ShellPath.parse("m1 1 10 0 0 10z")?.elements, [
            .move(CGPoint(x: 1, y: 1)), .line(CGPoint(x: 11, y: 1)), .line(CGPoint(x: 11, y: 11)), .close
        ])
        XCTAssertEqual(ShellPath.parse("M2,3H8V9h-2v-1")?.elements, [
            .move(CGPoint(x: 2, y: 3)), .line(CGPoint(x: 8, y: 3)), .line(CGPoint(x: 8, y: 9)),
            .line(CGPoint(x: 6, y: 9)), .line(CGPoint(x: 6, y: 8))
        ])
        XCTAssertEqual(ShellPath.parse("M0 0C1 2 3 4 5 6S9 10 11 12")?.elements, [
            .move(.zero),
            .cubic(CGPoint(x: 5, y: 6), control1: CGPoint(x: 1, y: 2), control2: CGPoint(x: 3, y: 4)),
            .cubic(CGPoint(x: 11, y: 12), control1: CGPoint(x: 7, y: 8), control2: CGPoint(x: 9, y: 10))
        ])
        XCTAssertEqual(ShellPath.parse("M0 0Q5 5 10 0T20 0")?.elements, [
            .move(.zero),
            .quad(CGPoint(x: 10, y: 0), control: CGPoint(x: 5, y: 5)),
            .quad(CGPoint(x: 20, y: 0), control: CGPoint(x: 15, y: -5))
        ])
        XCTAssertEqual(ShellPath.parse("M.5-1.5.5 1e1")?.elements, [
            .move(CGPoint(x: 0.5, y: -1.5)), .line(CGPoint(x: 0.5, y: 10))
        ])
    }

    func testArcsBecomeCurvesThroughTheirEndpoint() throws {
        assertRect(try bounds("M0 10 A10 10 0 0 1 20 10"), CGRect(x: 0, y: 0, width: 20, height: 10))
        assertRect(try bounds("M0 10 A10 10 0 0 0 20 10"), CGRect(x: 0, y: 10, width: 20, height: 10))
        assertRect(try bounds("M0 10 a10 10 0 1 0 20 0 a10 10 0 1 0 -20 0"), CGRect(x: 0, y: 0, width: 20, height: 20))
        assertRect(try bounds("M0 0 A1 1 0 0 1 10 0"), CGRect(x: 0, y: -5, width: 10, height: 5))
        XCTAssertEqual(ShellPath.parse("M0 0 A0 5 0 0 1 10 0")?.elements.last, .line(CGPoint(x: 10, y: 0)))
        guard case let .cubic(end, _, _)? = ShellPath.parse("M0 0a5 5 0 1010 0")?.elements.last else {
            return XCTFail("a packed arc should end in a curve")
        }
        XCTAssertEqual(end, CGPoint(x: 10, y: 0))
    }

    func testAnArcWithoutAMeasurableAngleIsAStraightLine() throws {
        let start = CGPoint.zero
        let end = CGPoint(x: 0, y: CGFloat.leastNonzeroMagnitude.squareRoot())
        let arc = try XCTUnwrap(ShellPath.parse("M\(start.x) \(start.y)A5 5 0 0 1 \(end.x) \(end.y)"))
        XCTAssertEqual(arc.elements, [.move(start), .line(end)])
        XCTAssertNil(arc.shape(fitting: nil, into: .zero))
    }

    func testMorphingAnEllipseAcrossEquivalentAxesPreservesItsExtent() throws {
        let start = try XCTUnwrap(ShellPath.parse("M10 0 A10 5 0 0 1 0 5")?.shape(fitting: nil, into: .zero))
        let swapped = try XCTUnwrap(ShellPath.parse("M10 0 A5 10 90 0 1 0 5")?.shape(fitting: nil, into: .zero))
        let swappedBounds = start.interpolated(to: swapped, at: 0.5).path().boundingBoxOfPath
        assertRect(swappedBounds, CGRect(x: 0, y: 0, width: 10, height: 5))
        let left = -5 * sqrt(2.0)
        for source in ["M10 0 A10 5 180 0 1 -10 0", "M10 0 A5 10 90 0 1 -10 0"] {
            let target = try XCTUnwrap(ShellPath.parse(source)?.shape(fitting: nil, into: .zero))
            let bounds = start.interpolated(to: target, at: 0.5).path().boundingBoxOfPath
            assertRect(bounds, CGRect(x: left, y: 0, width: 10 - left, height: 5))
        }
    }

    func testRotatingAnEllipsePreservesItsRadiiWithANonuniformViewBox() throws {
        let viewBox = CGRect(x: -2, y: -3, width: 20, height: 20)
        let size = CGSize(width: 40, height: 60)
        let radii = CGSize(width: 10, height: 5)
        let quarterTurn = CGFloat(90)
        let start = try XCTUnwrap(ShellPath.parse(
            "M\(radii.width) 0 A\(radii.width) \(radii.height) 0 0 1 0 \(radii.height)"
        )?.shape(fitting: viewBox, into: size))
        let target = try XCTUnwrap(ShellPath.parse(
            "M0 \(radii.width) A\(radii.width) \(radii.height) \(quarterTurn) 0 1 -\(radii.height) 0"
        )?.shape(fitting: viewBox, into: size))
        let midpoint = start.interpolated(to: target, at: 0.5).path()
        let halfway = quarterTurn / 2 * .pi / 180
        let scale = CGSize(width: size.width / viewBox.width, height: size.height / viewBox.height)
        let majorEnd = (radii.width * cos(halfway) - viewBox.minX) * scale.width
        let minorEnd = CGPoint(
            x: (-radii.height * sin(halfway) - viewBox.minX) * scale.width,
            y: (radii.height * cos(halfway) - viewBox.minY) * scale.height
        )
        let rounding = CGFloat.rounding(operations: FittedPointRounding.operations, at: size.height)
        XCTAssertEqual(midpoint.boundingBoxOfPath.maxX, majorEnd, accuracy: rounding)
        XCTAssertEqual(midpoint.currentPoint.x, minorEnd.x, accuracy: rounding)
        XCTAssertEqual(midpoint.currentPoint.y, minorEnd.y, accuracy: rounding)
    }

    func testOnlyAConcentricRoundCappedBandMorphsAsABand() throws {
        for gauge in [(side: 48, width: 4), (side: 72, width: 12)] {
            let size = CGSize(width: gauge.side, height: gauge.side)
            let bands = try celestialBands(side: gauge.side, width: gauge.width)
            XCTAssertEqual(bands.count, percentages.count)
            for band in bands {
                XCTAssertNotNil(ShellPath.parse(band)?.shape(fitting: nil, into: size), band)
            }
        }
        for (reason, outline) in [
            ("ring arcs off center", "M10 0 A10 10 0 0 1 0 10 A2 2 0 0 1 0 6 A8 8 0 0 0 6 0 A2 2 0 0 1 10 0 Z"),
            (
                "ring arcs the long way round",
                "M10 0 A10 10 0 1 1 -6 8 A1 1 0 0 1 -4.8 6.4 A8 8 0 1 0 8 0 A1 1 0 0 1 10 0 Z"
            )
        ] {
            let parsed = try XCTUnwrap(ShellPath.parse(outline), reason)
            XCTAssertNil(parsed.shape(fitting: nil, into: .zero), reason)
        }
    }

    private let percentages = 1 ... 100

    private func celestialBands(side: Int, width: Int) throws -> [String] {
        let geometry = try String(
            contentsOf: ShellStyleFixture.source("celestial").appendingPathComponent("lib/geometry.luau"),
            encoding: .utf8
        )
        let widget = try ShellRenderedWidget(
            name: "celestial-bands",
            source: """
            local geometry = require("../lib/geometry")
            function render(ctx)
                local rows = {}
                for percent = \(percentages.lowerBound), \(percentages.upperBound) do
                    rows[#rows + 1] = ui.text{ text = geometry.gauge(\(side), \(width), percent / 100).value }
                end
                return ui.column(rows)
            end
            """,
            modules: [.init(path: "celestial/lib/geometry.luau", source: geometry)],
            chunk: "@celestial/widgets/bands.luau"
        )
        widget.render(ShellBarData())
        return widget.strings().filter { $0.hasPrefix("M ") }
    }

    func testMalformedPathDataDrawsNothing() {
        XCTAssertNil(ShellPath.parse(""))
        XCTAssertNil(ShellPath.parse("10 10"))
        XCTAssertNil(ShellPath.parse("M0 0 L10"))
        XCTAssertNil(ShellPath.parse("M0 0 X10 10"))
        XCTAssertNil(ShellPath.parse("M0 0 Z 4 4"))
        XCTAssertNil(ShellPath.parse("M0 0 L1e9 0"))
    }

    func testPathElementsDeclareDataViewBoxAndFillRule() throws {
        let widget = try ShellRenderedWidget(name: "path", source: """
        function render(ctx) return ui.box{ w = 1, h = 1 } end
        function popout(ctx)
            return ui.row{
                ui.path{ d = "M0 0 L24 0 L24 24 Z", viewBox = { 0, 0, 24, 24 }, evenOdd = true,
                    enter = { d = "M12 12 L12 12 L12 12 Z" } },
                ui.path{ d = "M0 0 L4 4" },
            }
        end
        """)
        let tree = widget.renderPopout()
        XCTAssertEqual(tree.map(\.kind), [.group, .path, .path])
        XCTAssertEqual(widget.text.string(tree[1].content.text), "M0 0 L24 0 L24 24 Z")
        XCTAssertEqual(tree[1].content.params, SIMD4(0, 0, 24, 24))
        XCTAssertTrue(tree[1].content.evenOdd)
        XCTAssertEqual(widget.text.string(tree[1].paint.enter.path), "M12 12 L12 12 L12 12 Z")
        XCTAssertFalse(tree[2].content.evenOdd)
        widget.layoutPopout()
        XCTAssertEqual(widget.surface.size, CGSize(width: 24 + 16, height: 24))
    }

    func testPathsDrawAsShapeLayersFittedToTheirViewBox() throws {
        let widget = try ShellRenderedWidget(name: "path", source: """
        function render(ctx) return ui.box{ w = 1, h = 1 } end
        function popout(ctx)
            return ui.stack{ w = 48, h = 24,
                ui.path{ d = "M0 0 L24 0 L24 24 Z", viewBox = { 0, 0, 24, 24 }, fill = "accent", border = "foreground", borderWidth = 2 },
            }
        end
        """)
        widget.layoutPopout()
        ShellLayerScene.engineQueue.sync {}
        let shape = try XCTUnwrap(widget.layers().compactMap { $0 as? CAShapeLayer }.first)
        let path = try XCTUnwrap(shape.path)
        XCTAssertEqual(path.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 48, height: 24))
        XCTAssertNotNil(shape.fillColor)
        XCTAssertNotNil(shape.strokeColor)
        XCTAssertEqual(shape.lineWidth, 2)
        XCTAssertNil(shape.backgroundColor)
        XCTAssertEqual(shape.fillRule, .nonZero)
    }

    func testAMaskPathClipsItsStackToTheShape() throws {
        let widget = try ShellRenderedWidget(name: "path", source: """
        function render(ctx) return ui.box{ w = 1, h = 1 } end
        function popout(ctx)
            return ui.stack{ w = 40, h = 20, fill = "accent",
                ui.path{ d = "M0 0 L10 0 L10 10 Z", viewBox = { 0, 0, 10, 10 }, mask = true },
                ui.box{ w = 40, h = 20, fill = "foreground" },
            }
        end
        """)
        widget.layoutPopout()
        ShellLayerScene.engineQueue.sync {}
        let host = try XCTUnwrap(widget.layers().first { $0.mask != nil })
        let mask = try XCTUnwrap(host.mask as? CAShapeLayer)
        XCTAssertEqual(try XCTUnwrap(mask.path).boundingBoxOfPath, CGRect(x: 0, y: 0, width: 40, height: 20))
        let shape = try XCTUnwrap(host.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        XCTAssertTrue(shape.isHidden)
    }
}
