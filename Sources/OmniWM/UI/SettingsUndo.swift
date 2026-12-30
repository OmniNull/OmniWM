// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

@MainActor
struct SettingsSnapshot {
    let matches: () -> Bool
    let restore: (SettingsUndo) -> Void
    let now: () -> () -> Bool
    let step: ShellUndoStep?

    static func capture<Value: Equatable>(
        _ read: @escaping () -> Value,
        restore write: @escaping (Value) -> Void
    ) -> Self {
        let value = read()
        return capture(read, initial: value, step: nil, restoring: { _ in write(value) })
    }

    static func capture(
        _ read: @escaping () -> some Equatable,
        step: ShellUndoStep? = nil,
        restoring restore: @escaping (SettingsUndo) -> Void
    ) -> Self {
        capture(read, initial: read(), step: step, restoring: restore)
    }

    private static func capture<Value: Equatable>(
        _ read: @escaping () -> Value, initial: Value, step: ShellUndoStep?,
        restoring restore: @escaping (SettingsUndo) -> Void
    ) -> Self {
        let now = {
            let value = read()
            return { read() == value }
        }
        return Self(matches: { read() == initial }, restore: restore, now: now, step: step)
    }

    func whenever(_ isHere: @escaping () -> Bool) -> Self {
        Self(matches: { isHere() && matches() }, restore: restore, now: {
            let isSame = now()
            return { isHere() && isSame() }
        }, step: step)
    }
}

@MainActor
@Observable
final class SettingsUndo {
    struct Step {
        var serial = 0
        let name: String
        let before: SettingsSnapshot
        let isLast: () -> Bool
        var merging: String?
    }

    static let limit = 50

    private struct OpenStep {
        let name: String
        let before: SettingsSnapshot
        let capture: () -> SettingsSnapshot
        var merging: String?
        var isLast: (() -> Bool)?
    }

    @ObservationIgnored var isWaiting: () -> Bool = { false }
    private var steps: [Step] = []
    private var recording: String?
    @ObservationIgnored private var restoring = 0
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var requested: [Int] = []
    @ObservationIgnored private var open: OpenStep? {
        didSet { if recording != open?.name { recording = open?.name } }
    }

    var current: Step? {
        steps.last { $0.isLast() }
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
        else if let step = open, !(step.isLast ?? step.before.matches)() { begin(step.name, capture: step.capture) }
        if let shell = open?.before.step {
            ShellUndoStep.$recording.withValue(shell, operation: edit)
        } else {
            edit()
        }
        if let step = open {
            let shellDrag = step.before.step != nil && step.isLast != nil
            open?.isLast = shellDrag || !step.before.matches() ? step.before.now() : nil
        }
        if !isPartOfAStep { end() }
    }

    func begin(_ name: String, merging key: String? = nil, capture: @escaping () -> SettingsSnapshot) {
        end()
        if let key, let last = steps.last, last.merging == key, last.isLast() {
            steps.removeLast()
            open = OpenStep(name: name, before: last.before, capture: capture, merging: key, isLast: last.isLast)
        } else {
            open = OpenStep(name: name, before: capture(), capture: capture, merging: key)
        }
    }

    func end() {
        defer { open = nil }
        guard let open, let isLast = open.isLast else { return }
        append(Step(name: open.name, before: open.before, isLast: isLast, merging: open.merging))
    }

    func record(_ name: String, before: SettingsSnapshot) {
        guard !before.matches() else { return }
        end()
        append(Step(name: name, before: before, isLast: before.now()))
    }

    private func append(_ step: Step) {
        serial += 1
        var step = step
        step.serial = serial
        steps.append(step)
        if steps.count > Self.limit { steps.removeFirst(steps.count - Self.limit) }
    }

    func restore(_ work: @escaping @MainActor () async -> Void, in saves: ShellSaves) {
        restoring += 1
        saves.run { [self] in
            await work()
            restoring -= 1
            while restoring == 0, !requested.isEmpty {
                let boundary = requested.removeFirst()
                if !isWaiting() { undo(through: boundary) }
            }
        }
    }

    func undo() {
        guard restoring > 0 || !isWaiting() else { return }
        end()
        guard let boundary = steps.last?.serial else { return }
        guard restoring == 0 else {
            if requested.count < Self.limit { requested.append(boundary) }
            return
        }
        undo(through: boundary)
    }

    private func undo(through boundary: Int) {
        while let index = steps.lastIndex(where: { $0.serial <= boundary }) {
            let step = steps.remove(at: index)
            guard step.isLast() else { continue }
            step.before.restore(self)
            return
        }
    }
}
