// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMIPC

enum FloatPlacement: String, CaseIterable {
    case none, beside, cover
}

enum Case: Equatable {
    case focus(crossApp: Bool, float: FloatPlacement)
    case raiseAllFloating
    case workspaceSlide

    static let all: [Case] = [false, true].flatMap { crossApp in
        FloatPlacement.allCases.map { Case.focus(crossApp: crossApp, float: $0) }
    } + [.raiseAllFloating, .workspaceSlide]

    var name: String {
        switch self {
        case let .focus(crossApp, float):
            "focus-\(crossApp ? "cross-app" : "same-app")-\(float.rawValue)"
        case .raiseAllFloating:
            "raise-all-floating"
        case .workspaceSlide:
            "workspace-slide"
        }
    }
}

struct SceneSkipped: Error, CustomStringConvertible {
    let description: String
}

struct Scene {
    let windows: [FixtureWindow]
    let tiles: [FixtureWindow]
    let float: FixtureWindow?
    let placement: FloatPlacement
    let workspaces: [IPCWorkspaceQuerySnapshot]
}

enum SceneGeometry {
    static let focusColumnPercent = 30
    static let focusColumnSpan = "\(focusColumnPercent)%"
    static let floatFraction: CGFloat = 0.5
    static let wholePointWidthSlack: CGFloat = 1

    static func floatFrame(_ placement: FloatPlacement, tiles: [CGRect], display: CGRect) -> CGRect? {
        let union = tiles.dropFirst().reduce(tiles[0]) { $0.union($1) }
        switch placement {
        case .none:
            return nil
        case .beside:
            let strip = widestStrip(beside: union, on: display)
            let size = CGSize(width: tiles[0].width * floatFraction, height: tiles[0].height * floatFraction)
            return CGRect(
                x: strip.minX + (strip.width - size.width) / 2, y: union.midY - size.height / 2,
                width: size.width, height: size.height
            )
        case .cover:
            return Screen.mainVisibleFrame()
        }
    }

    static func inside(_ tile: CGRect) -> CGRect {
        tile.insetBy(dx: tile.width * (1 - floatFraction) / 2, dy: tile.height * (1 - floatFraction) / 2)
    }

    static func rounded(_ rect: CGRect) -> [Int] {
        [rect.minX, rect.minY, rect.width, rect.height].map { Int($0.rounded()) }
    }

    static func exact(_ rect: CGRect) -> [Double] {
        [rect.minX, rect.minY, rect.width, rect.height].map { Double($0) }
    }

    static func widestStrip(beside tiles: CGRect, on display: CGRect) -> (minX: CGFloat, width: CGFloat) {
        let left = tiles.minX - display.minX
        let right = display.maxX - tiles.maxX
        return left > right ? (display.minX, left) : (tiles.maxX, right)
    }

    static func holds(_ placement: FloatPlacement, float: CGRect, tiles: [CGRect]) -> Bool {
        switch placement {
        case .none: true
        case .beside: tiles.allSatisfy { !$0.intersects(float) }
        case .cover: tiles.allSatisfy { float.contains($0) }
        }
    }
}

extension Session {
    func build(_ testCase: Case) throws -> Scene {
        let display = Screen.mainBounds()
        let initial = CGSize(
            width: display.width * SceneGeometry.floatFraction,
            height: display.height * SceneGeometry.floatFraction
        )
        switch testCase {
        case let .focus(crossApp, float):
            return try buildFocus(crossApp: crossApp, float: float, initial: initial, display: display)
        case .raiseAllFloating:
            return try buildRaise(initial: initial)
        case .workspaceSlide:
            return try buildSlide(initial: initial)
        }
    }

    private func buildFocus(crossApp: Bool, float: FloatPlacement, initial: CGSize, display: CGRect) throws -> Scene {
        let workspace = try emptyWorkspaces(count: 1)[0]
        let tiles = try admitted([
            open("A1", in: apps[0], size: initial),
            open(crossApp ? "B1" : "A2", in: apps[crossApp ? 1 : 0], size: initial)
        ])
        try requireCleanScene(tiles)
        try gather(tiles, on: workspace)
        for tile in tiles {
            try perform(
                Requests.window("set-container-primary-span", tile.id, SceneGeometry.focusColumnSpan),
                "set \(tile.label) to \(SceneGeometry.focusColumnSpan)"
            )
        }
        let tileFrames = try settledTiles(tiles, display: display)
        var floating: FixtureWindow?
        if float != .none {
            guard let rect = SceneGeometry.floatFrame(float, tiles: tileFrames, display: display),
                  SceneGeometry.holds(float, float: rect, tiles: tileFrames)
            else { throw DriverError("the tiles leave no room for a \(float.rawValue) float") }
            floating = try openFloat(on: workspace, frame: rect)
        }
        try focus(tiles[0])
        let windows = tiles + (floating.map { [$0] } ?? [])
        return Scene(windows: windows, tiles: tiles, float: floating, placement: float, workspaces: [workspace])
    }

    private func buildRaise(initial: CGSize) throws -> Scene {
        let workspace = try emptyWorkspaces(count: 1)[0]
        let tiles = try admitted([open("T", in: apps[0], size: initial)])
        try requireCleanScene(tiles)
        let utilities = try visibleOwnedUtilities()
        guard utilities.isEmpty else {
            throw SceneSkipped(description: "the command would also raise \(utilities.joined(separator: ", "))")
        }
        try gather(tiles, on: workspace)
        guard let visible = Screen.mainVisibleFrame() else { throw DriverError("no main screen") }
        let floating = try openFloat(on: workspace, frame: SceneGeometry.inside(visible))
        return Scene(
            windows: tiles + [floating], tiles: tiles, float: floating, placement: .cover, workspaces: [workspace]
        )
    }

    private func buildSlide(initial: CGSize) throws -> Scene {
        let pair = try emptyWorkspaces(count: 2)
        let windows = try admitted([
            open("S1", in: apps[0], size: initial),
            open("S2", in: apps[1], size: initial)
        ])
        for (window, workspace) in zip(windows, pair).reversed() {
            try gather([window], on: workspace)
        }
        return Scene(windows: windows, tiles: windows, float: nil, placement: .none, workspaces: pair)
    }

    private func requireCleanScene(_ fixtures: [FixtureWindow]) throws {
        let intruders = try foreignFloats(fixtures)
        guard intruders.isEmpty else {
            throw SceneSkipped(
                description: "other windows would change the scene: \(intruders.joined(separator: ", "))"
            )
        }
    }

    private func gather(_ windows: [FixtureWindow], on workspace: IPCWorkspaceQuerySnapshot) throws {
        let name = workspace.rawName ?? ""
        for window in windows {
            try perform(
                Requests.window("move-to-workspace", window.id, name),
                "move \(window.label) to workspace \(name)"
            )
        }
        try focusWorkspace(name)
        try waitForWindows("windows gathered on workspace \(name)") { snapshots in
            windows.allSatisfy { window in
                snapshots.contains { $0.id == window.id && $0.workspace?.id == workspace.id && $0.isVisible == true }
            }
        }
    }

    private func openFloat(on workspace: IPCWorkspaceQuerySnapshot, frame: CGRect) throws -> FixtureWindow {
        let window = try admitted([open("F", in: apps[1], frame: frame, floating: true)])[0]
        let snapshot = try windows(IPCQuerySelectors(window: window.id)).first
        guard snapshot?.mode == .floating else { throw DriverError("OmniWM did not float \(window.label)") }
        if snapshot?.workspace?.id != workspace.id || snapshot?.isVisible != true {
            try gather([window], on: workspace)
        }
        return window
    }

    private func settledTiles(_ tiles: [FixtureWindow], display: CGRect) throws -> [CGRect] {
        var frames: [CGRect] = []
        try waitForWindows("tiles settled at \(SceneGeometry.focusColumnSpan) with a free strip") { snapshots in
            let found = tiles.compactMap { tile in snapshots.first { $0.id == tile.id } }
            frames = tiles.compactMap { reportedFrame(of: $0) }
            let widest = display.width * CGFloat(SceneGeometry.focusColumnPercent) / 100
            guard found.count == tiles.count, frames.count == tiles.count, let first = frames.first,
                  Set(found.compactMap(\.columnIndex)).count == tiles.count,
                  frames.allSatisfy({ display.contains($0) && $0.width <= widest }),
                  frames.allSatisfy({ abs($0.width - first.width) <= SceneGeometry.wholePointWidthSlack })
            else { return false }
            let union = frames.dropFirst().reduce(first) { $0.union($1) }
            return SceneGeometry.widestStrip(beside: union, on: display).width >= first.width * SceneGeometry
                .floatFraction
        }
        return frames
    }
}
