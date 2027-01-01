// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMAutomation
import OmniWMScriptHost
import QuartzCore
import XCTest

let failureBound: TimeInterval = 30

func assertRepeatsForever(
    _ animation: CAAnimation?, file: StaticString = #filePath, line: UInt = #line
) throws {
    let animation = try XCTUnwrap(animation, file: file, line: line)
    let range = animation.preferredFrameRateRange
    let expected = CAAnimation.endlessFrameRates
    XCTAssertEqual(animation.repeatCount, .infinity, file: file, line: line)
    XCTAssertEqual(
        [range.minimum, range.maximum, range.preferred], [expected.minimum, expected.maximum, expected.preferred],
        file: file, line: line
    )
}

func serialTestQueue(_ label: String) -> DispatchSerialQueue {
    DispatchSerialQueue(label: label, qos: .unspecified, attributes: [], autoreleaseFrequency: .workItem, target: nil)
}

func notificationPreferences(_ apps: [[String: Any]]) throws -> Data {
    let root: [String: Any] = ["version": ShellNotificationPreferences.supportedVersion, "apps": apps]
    return try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
}

func floatStored<T: BinaryFloatingPoint>(_ value: T) -> T {
    T(Float(value))
}

extension BinaryFloatingPoint {
    static func rounding(operations: Int, at magnitude: Self) -> Self {
        Self(operations) * abs(magnitude).ulp
    }

    static func floatRounding(operations: Int, at magnitude: Self) -> Self {
        Self(operations) * Self(abs(Float(magnitude)).ulp)
    }
}

func recipeStored<T: BinaryFloatingPoint>(_ value: T) -> T {
    T(Double(Float(value).description) ?? .nan)
}

func pathNumber(_ value: Double) -> Double {
    Double(String(format: "%.3f", value)) ?? .nan
}

enum ShellContextDataExample {
    static let visibleContainersMarker = "`ctx.data.visibleContainers` is"

    static func visibleContainersWidget() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let page = try String(
            contentsOf: root.appendingPathComponent("website/src/content/docs/omnishell/reference/context-data.mdx"),
            encoding: .utf8
        )
        let marker = try XCTUnwrap(page.range(of: visibleContainersMarker))
        let start = try XCTUnwrap(page.range(of: "```lua\n", range: marker.upperBound ..< page.endIndex))
        let end = try XCTUnwrap(page.range(of: "\n```", range: start.upperBound ..< page.endIndex))
        return String(page[start.upperBound ..< end.lowerBound])
    }

    static func visibleContainersLabel(_ count: Int) -> String {
        count == IPCVisibleContainerCounts.range.lowerBound ? "VC Off" : "VC \(count)"
    }
}

struct MissingTestPrerequisite: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

func boundedChanges() -> (changes: AsyncStream<Void>, changed: AsyncStream<Void>.Continuation) {
    let (changes, changed) = AsyncStream.makeStream(of: Void.self)
    DispatchQueue.main.asyncAfter(deadline: .now() + failureBound) { changed.finish() }
    return (changes, changed)
}

extension AsyncStream<Void> {
    @MainActor
    func wait(
        _ description: @autoclosure () -> String = "",
        file: StaticString = #filePath,
        line: UInt = #line,
        arming arm: () -> Void = {},
        until condition: () -> Bool
    ) async {
        var iterator = makeAsyncIterator()
        while !condition() {
            arm()
            guard await iterator.next() != nil else {
                let detail = description()
                XCTFail(
                    "The condition did not hold when the changes ended\(detail.isEmpty ? "" : ": \(detail)")",
                    file: file,
                    line: line
                )
                return
            }
        }
    }
}

@MainActor
func waitForApply(
    to surfaces: [ShellWidgetSurface],
    file: StaticString = #filePath,
    line: UInt = #line,
    until condition: () -> Bool
) async {
    let (changes, changed) = boundedChanges()
    let installed = surfaces.map(\.onMove)
    for (surface, onMove) in zip(surfaces, installed) {
        surface.onMove = {
            onMove?()
            changed.yield()
        }
    }
    defer {
        for (surface, onMove) in zip(surfaces, installed) {
            surface.onMove = onMove
        }
    }
    await changes.wait(file: file, line: line, until: condition)
}

@MainActor
func waitForWidgetReport(
    of host: ShellWidgetHost,
    _ description: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line,
    until condition: () -> Bool
) async {
    let (changes, changed) = boundedChanges()
    let published = host.onWidgetsChange, demanded = host.onVisibleContainersDemandChange
    host.onWidgetsChange = {
        published?()
        changed.yield()
    }
    host.onVisibleContainersDemandChange = {
        demanded?($0)
        changed.yield()
    }
    defer {
        host.onWidgetsChange = published
        host.onVisibleContainersDemandChange = demanded
    }
    await changes.wait(description(), file: file, line: line, until: condition)
}

@MainActor
func waitForShaders(
    in library: ShellShaderLibrary,
    file: StaticString = #filePath,
    line: UInt = #line,
    until condition: () -> Bool
) async {
    let (changes, changed) = boundedChanges()
    let onChange = library.onChange
    let onAssetChange = library.onAssetChange
    library.onChange = {
        onChange?()
        changed.yield()
    }
    library.onAssetChange = { url in
        onAssetChange?(url)
        changed.yield()
    }
    defer {
        library.onChange = onChange
        library.onAssetChange = onAssetChange
    }
    await changes.wait(file: file, line: line, until: condition)
}

@MainActor
func waitForFrames(
    in scene: ShellLayerScene,
    file: StaticString = #filePath,
    line: UInt = #line,
    until condition: () -> Bool
) async {
    let (changes, changed) = boundedChanges()
    let observations = ShellLayerScene.engineQueue.sync {
        scene.layers.values.map { $0.observe(\.contents) { _, _ in changed.yield() } }
    }
    defer { ShellLayerScene.engineQueue.sync { observations.forEach { $0.invalidate() } } }
    await changes.wait(file: file, line: line, until: condition)
}

struct LayoutChangeMissing: Error, CustomStringConvertible {
    var description: String {
        "no change arrived"
    }
}

extension AsyncStream<Void>.Iterator {
    mutating func change(file: StaticString = #filePath, line: UInt = #line) async throws {
        guard await next() != nil else {
            XCTFail("No change arrived before the stream ended", file: file, line: line)
            throw LayoutChangeMissing()
        }
    }
}

extension ShellProfiles {
    static func setValue<Value: Encodable>(_ value: Value?, at key: [String], in shellDirectory: URL) throws -> Bool {
        try setNodes([(key, value.map { try .encoding($0) })], in: shellDirectory)
    }
}

extension ShellRequest {
    init?(_ text: String) {
        self.init(words: text.split(whereSeparator: \.isWhitespace).map(String.init))
    }
}

extension ShellConfig {
    static func load(shellDirectory: URL) -> ShellConfig? {
        var problems: [String] = []
        return load(shellDirectory: shellDirectory, problems: &problems)
    }
}

extension ShellWidgetPackage {
    func load(source: String) async -> ShellScriptFailure? {
        await load(ShellWidgetSource(chunk: "=\(name)", main: source, modules: []))
    }
}

extension CALayer {
    var flattened: [CALayer] {
        [self] + (sublayers ?? []).flatMap(\.flattened)
    }
}

extension ShellTextStore {
    func ingest(wire output: [UInt8]) {
        output.withUnsafeBytes { buffer in
            let header = buffer.loadUnaligned(as: omni_wire_header.self)
            let offset = MemoryLayout<omni_wire_header>.stride
                + Int(header.node_count) * MemoryLayout<omni_wire_node>.stride
            ingest(Array(buffer[offset...]), count: Int(header.string_count))
        }
    }
}

extension ShellWidgetHost {
    func failure(of widget: String) -> ShellWidgetFailure? {
        failures.first { $0.widget == widget }
    }

    func widgetSlots(for monitor: Monitor.ID) -> [WorkspaceBarShellWidget] {
        slots(for: monitor).filter { $0.id != ShellFailureBadge.slot }
    }
}
