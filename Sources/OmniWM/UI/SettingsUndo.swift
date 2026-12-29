// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

@MainActor
struct SettingsSnapshot {
    let matches: () -> Bool
    let restore: () -> Void

    static func capture<Value: Equatable>(
        _ read: @escaping () -> Value,
        restore write: @escaping (Value) -> Void
    ) -> Self {
        let value = read()
        return Self(matches: { read() == value }, restore: { write(value) })
    }
}

@MainActor
@Observable
final class SettingsUndo {
    struct Step {
        let name: String
        let before: SettingsSnapshot
        let after: SettingsSnapshot
        var merging: String?
    }

    static let limit = 50

    private struct OpenStep {
        let name: String
        let before: SettingsSnapshot
        let capture: () -> SettingsSnapshot
        var merging: String?
        var after: SettingsSnapshot?
    }

    private var steps: [Step] = []
    private var recording: String?
    @ObservationIgnored private var open: OpenStep? {
        didSet { if recording != open?.name { recording = open?.name } }
    }

    var current: Step? {
        steps.last { $0.after.matches() }
    }

    var name: String? {
        recording ?? current?.name
    }

    var isRecording: Bool {
        open != nil
    }

    func perform(
        _ name: String, merging key: String? = nil, capture: @escaping () -> SettingsSnapshot, _ edit: () -> Void
    ) {
        let isPartOfAStep = isRecording
        if !isPartOfAStep { begin(name, merging: key, capture: capture) }
        else if let step = open, !(step.after ?? step.before).matches() { begin(step.name, capture: step.capture) }
        edit()
        if let step = open { open?.after = step.before.matches() ? nil : step.capture() }
        if !isPartOfAStep { end() }
    }

    func begin(_ name: String, merging key: String? = nil, capture: @escaping () -> SettingsSnapshot) {
        end()
        if let key, let last = steps.last, last.merging == key, last.after.matches() {
            steps.removeLast()
            open = OpenStep(name: name, before: last.before, capture: capture, merging: key, after: last.after)
        } else {
            open = OpenStep(name: name, before: capture(), capture: capture, merging: key)
        }
    }

    func end() {
        defer { open = nil }
        guard let open, let after = open.after else { return }
        steps.append(Step(name: open.name, before: open.before, after: after, merging: open.merging))
        if steps.count > Self.limit { steps.removeFirst(steps.count - Self.limit) }
    }

    func undo() {
        end()
        while let step = steps.popLast() {
            guard step.after.matches() else { continue }
            step.before.restore()
            return
        }
    }
}
