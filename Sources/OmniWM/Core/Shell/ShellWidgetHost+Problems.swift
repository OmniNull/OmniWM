// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

struct ShellWidgetProblems: Equatable {
    static let limit = Int(OMNI_PROBLEM_LIMIT)

    var script: [String] = []
    var pictures: [String] = []

    var all: [String] {
        Array((script + pictures).prefix(Self.limit))
    }

    var summary: String? {
        let all = all
        guard let first = all.first else { return nil }
        return all.count == 1 ? first : "\(first) (and \(all.count - 1) more)"
    }
}

extension ShellWidgetHost {
    func receive(_ problems: [String], from generation: Int, of name: String) {
        guard let state = widgets[name], state.generation == generation, state.problems.script != problems
        else { return }
        state.problems.script = problems
        problemsChanged()
    }

    func receive(missingPicture problem: String, of state: WidgetState) {
        guard widgets[state.name] === state, state.problems.pictures.count < ShellWidgetProblems.limit,
              !state.problems.pictures.contains(problem)
        else { return }
        Log.shell.notice("Widget \(state.name): \(problem)")
        state.problems.pictures.append(problem)
        problemsChanged()
    }

    func dropReplacedPictures(of state: WidgetState, for delivery: ShellWidgetDelivery) -> Bool {
        guard delivery.generation != state.renderedGeneration, !state.problems.pictures.isEmpty else { return false }
        state.problems.pictures = []
        return true
    }

    private func problemsChanged() {
        refreshSlots()
        onLayoutChange()
        publishToggleNames()
    }

    static func missingWidget(_ name: String) -> String {
        "shell.luau names a widget \"\(name)\" that is not in any widgets folder."
    }

    func adopt(missingWidgets names: [String]) {
        for name in names where !missingWidgets.contains(name) { Log.shell.error(Self.missingWidget(name)) }
        missingWidgets = names
    }

    typealias PlacedWidget = (rank: (lane: Int, rank: Int), widget: WorkspaceBarShellWidget)

    func placeMissingWidgets(_ priorities: [String: Int], in placed: inout [Monitor.ID: [PlacedWidget]]) {
        for name in missingWidgets {
            guard let lane = config.barLane(of: name) else { continue }
            let rank = (ShellLane.allCases.firstIndex(of: lane) ?? 0, config.lane(of: name).rank)
            let failure = ShellWidgetFailure(
                message: Self.missingWidget(name), source: shellDirectory.appendingPathComponent("shell.luau")
            )
            for key in bars.keys where Self.shows(lane, on: key.island) {
                placed[key.monitor, default: []].append((rank, WorkspaceBarShellWidget(
                    id: name, size: .zero, lane: lane, island: key.island, failure: failure,
                    priority: priorities[name] ?? .max
                )))
            }
        }
    }

    static func shows(_ lane: ShellLane, on island: WorkspaceBarIslandSlice, spansIslands: Bool = false) -> Bool {
        switch island {
        case .all: true
        case .active: spansIslands || lane != .trailing
        case .secondary: spansIslands || lane == .trailing
        }
    }
}
