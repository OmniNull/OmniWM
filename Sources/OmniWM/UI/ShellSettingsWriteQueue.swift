// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

@MainActor
@Observable
final class ShellSettingsWriteQueue {
    struct Target: Hashable, Sendable {
        let profile: String
        var monitor: Monitor.ID?
        let path: [String]
    }

    private struct Save {
        let value: any Sendable
        let step: ShellUndoStep?
        let write: @MainActor () async throws -> Void
    }

    private struct Entry {
        var saves: [Save]
        var running = true
        var failure: String?
    }

    private var entries: [Target: Entry] = [:]
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []

    var failures: [Target: String] {
        entries.compactMapValues(\.failure)
    }

    func value<Value>(for target: Target, as _: Value.Type = Value.self) -> Value? {
        guard let save = entries[target]?.saves.last else { return nil }
        return save.value as? Value
    }

    func failure(for target: Target) -> String? {
        entries[target]?.failure
    }

    func submit<Value: Sendable>(
        _ value: Value, for target: Target, write: @escaping @MainActor (Value) async throws -> Void
    ) {
        let step = ShellUndoStep.recording
        let save = Save(value: value, step: step) {
            try await ShellUndoStep.$recording.withValue(step) { try await write(value) }
        }
        guard var entry = entries[target], entry.running else {
            entries[target] = Entry(saves: [save])
            Task { await run(target) }
            return
        }
        if entry.saves.count > 1, entry.saves.last?.step === step { entry.saves.removeLast() }
        entry.saves.append(save)
        entries[target] = entry
    }

    func retry(_ target: Target) {
        guard var entry = entries[target], !entry.running, entry.failure != nil else { return }
        entry.running = true
        entry.failure = nil
        entries[target] = entry
        Task { await run(target) }
    }

    func discard(_ target: Target) {
        guard entries[target]?.running == false else { return }
        entries[target] = nil
    }

    func discard(_ step: ShellUndoStep) {
        entries = entries.filter { $0.value.running || $0.value.saves.last?.step !== step }
    }

    var isSaving: Bool {
        entries.values.contains(where: \.running)
    }

    func drain() async -> Bool {
        while isSaving {
            await withCheckedContinuation { waiters.append($0) }
        }
        return failures.isEmpty
    }

    private func run(_ target: Target) async {
        while let save = entries[target]?.saves.first {
            var failure: String?
            do { try await save.write() }
            catch is CancellationError {
                entries[target] = nil
                break
            } catch { failure = error.localizedDescription }
            guard var entry = entries[target] else { break }
            if entry.saves.count > 1 {
                entry.saves.removeFirst()
                entries[target] = entry
                continue
            }
            if let failure {
                entry.running = false
                entry.failure = failure
                entries[target] = entry
            } else {
                entries[target] = nil
            }
            break
        }
        guard !isSaving else { return }
        let resumed = waiters
        waiters.removeAll()
        for waiter in resumed {
            waiter.resume()
        }
    }
}
