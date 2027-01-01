// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

struct ShellMissingPicture: Equatable {
    let source: String
    let isSymbol: Bool
    var message: String

    init(symbol name: String) {
        source = name
        isSymbol = true
        message = "There is no symbol named \"\(name)\"."
    }

    init(file path: String, problem: String) {
        source = path
        isSymbol = false
        message = problem
    }
}

struct ShellWidgetProblems: Equatable {
    static let limit = Int(OMNI_PROBLEM_LIMIT)

    var script: [String] = []
    var pictures: [ShellMissingPicture] = []

    var all: [String] {
        Array((script + pictures.map(\.message)).prefix(Self.limit))
    }

    var summary: String? {
        guard let first = script.first ?? pictures.first?.message else { return nil }
        let count = min(script.count + pictures.count, Self.limit)
        return count == 1 ? first : "\(first) (and \(count - 1) more)"
    }
}

extension ShellWidgetHost {
    func receive(_ problems: [String], from generation: Int, of name: String) {
        guard let state = widgets[name], state.generation == generation, state.problems.script != problems
        else { return }
        state.problems.script = problems
        showFailures()
        publishToggleNames()
    }

    func receive(missingPicture picture: ShellMissingPicture, of state: WidgetState) {
        guard widgets[state.name] === state, !state.problems.pictures.contains(where: {
            $0.source == picture.source && $0.isSymbol == picture.isSymbol
        }) else { return }
        if state.problems.pictures.count == ShellWidgetProblems.limit {
            state.problems.pictures = shownPictures(of: state)
        }
        guard state.problems.pictures.count < ShellWidgetProblems.limit else { return }
        Log.shell.notice("Widget \(state.name): \(picture.message)")
        state.problems.pictures.append(picture)
        showFailures()
        publishToggleNames()
    }

    @inline(never)
    func dropUnusedPictures(of state: WidgetState) {
        afterDrawing { [weak self] in
            guard let self else { return }
            let pictures = shownPictures(of: state)
            guard pictures != state.problems.pictures else { return }
            state.problems.pictures = pictures
            showFailures()
            publishToggleNames()
        }
    }

    private func shownPictures(of state: WidgetState) -> [ShellMissingPicture] {
        let surfaces = surfaces(of: state)
        return state.problems.pictures.filter { picture in surfaces.contains { $0.shows(picture) } }
    }

    func missesPictures(_ state: WidgetState) -> Bool {
        state.problems.pictures.contains {
            $0.isSymbol || resources.images.image(
                $0.source, folders: folders(of: state), packages: state.assetPackages
            ) == nil
        }
    }

    func dropFoundPictures() {
        var changed = false
        for state in widgets.values where state.problems.pictures.contains(where: { !$0.isSymbol }) {
            let folders = folders(of: state)
            let pictures = state.problems.pictures.compactMap { picture -> ShellMissingPicture? in
                guard !picture.isSymbol else { return picture }
                _ = resources.images.image(picture.source, folders: folders, packages: state.assetPackages)
                var picture = picture
                guard let problem = resources.images.problem(
                    with: picture.source, folders: folders, packages: state.assetPackages
                ) else { return nil }
                picture.message = problem
                return picture
            }
            changed = changed || pictures != state.problems.pictures
            state.problems.pictures = pictures
        }
        guard changed else { return }
        showFailures()
        publishToggleNames()
    }

    func dropReplacedPictures(of state: WidgetState, for delivery: ShellWidgetDelivery) -> Bool {
        guard delivery.generation != state.renderedGeneration, !state.problems.pictures.isEmpty else { return false }
        state.problems.pictures = []
        return true
    }

    func showFailures() {
        guard updateFailures() else { return }
        refreshSlots()
        onLayoutChange()
    }

    func clearSlots() {
        placedSlots = [:]
        failures = []
    }

    @inline(never)
    func checkFailures(of names: some Sequence<String>) {
        let drawn = names.compactMap { name in widgets[name].map { ($0, $0.renderedGeneration) } }
        afterDrawing { [weak self] in
            for (state, generation) in drawn { state.checkedGeneration = generation }
            self?.showFailures()
        }
    }

    private func afterDrawing(_ body: @escaping @MainActor @Sendable () -> Void) {
        ShellLayerScene.engineQueue.async { DispatchQueue.main.async(execute: body) }
    }

    func willDraw(_ state: WidgetState) -> Bool {
        state.instances.keys.contains { $0.placement != .island || islandData[$0]?.surface?.visible == true }
    }

    func updateFailures() -> Bool {
        var next = widgets.values.compactMap(failure(of:))
        next += missingWidgets.map {
            ShellWidgetFailure(
                widget: $0, message: Self.missingWidget($0),
                source: shellDirectory.appendingPathComponent("shell.luau"), isError: true
            )
        }
        next.sort { $0.isError == $1.isError ? $0.widget < $1.widget : $0.isError }
        guard next != failures else { return false }
        failures = next
        return true
    }

    private func failure(of state: WidgetState) -> ShellWidgetFailure? {
        func entry(_ message: String, at source: URL? = nil, isError: Bool = true) -> ShellWidgetFailure {
            ShellWidgetFailure(
                widget: state.name, message: message, source: source ?? state.sourceURL, isError: isError
            )
        }
        if let error = state.lastFailure { return entry(error.message) }
        if let fallback = state.fallback, let trip = trips[state.name] {
            return entry("Using the built-in \(state.name): \(fallback.message)", at: trip.source)
        }
        for surface in surfaces(of: state) {
            if let shader = surface.shaderFailure { return entry(shader.message, at: shader.source) }
        }
        if let summary = state.problems.summary { return entry(summary, isError: false) }
        guard state.generation != state.checkedGeneration, willDraw(state) else { return nil }
        return failures.first { $0.widget == state.name }
    }

    static func missingWidget(_ name: String) -> String {
        "shell.luau names a widget \"\(name)\" that is not in any widgets folder."
    }

    func adopt(missingWidgets names: [String]) {
        for name in names where !missingWidgets.contains(name) { Log.shell.error(Self.missingWidget(name)) }
        missingWidgets = names
    }

    typealias PlacedWidget = (rank: (lane: Int, rank: Int), widget: WorkspaceBarShellWidget)

    func placeFailureBadge(in placed: inout [Monitor.ID: [PlacedWidget]]) {
        let lane = ShellLane.trailing
        for (key, bar) in bars
            where Self.shows(lane, on: key.island) && bar.style.height >= ShellFailureBadge.size.height
        {
            placed[key.monitor, default: []].append((
                rank: (ShellLane.allCases.firstIndex(of: lane) ?? 0, .min),
                widget: WorkspaceBarShellWidget(
                    id: ShellFailureBadge.slot, size: ShellFailureBadge.size, lane: lane, island: key.island,
                    priority: ShellFailureBadge.priority
                )
            ))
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
