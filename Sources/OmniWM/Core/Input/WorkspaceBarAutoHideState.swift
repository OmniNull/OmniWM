// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct WorkspaceBarAutoHideTarget {
    let id: Monitor.ID
    let monitorFrame: CGRect
    let activationRegions: [CGRect]
    let retentionRegions: [CGRect]

    init(monitor: Monitor, frames: [CGRect], resolved: ResolvedBarSettings) {
        id = monitor.id
        monitorFrame = monitor.frame
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)
        let regions = frames.map { geometry.autoHideRegions(frame: $0, monitor: monitor, resolved: resolved) }
        activationRegions = regions.map(\.activation)
        retentionRegions = regions.map(\.retention)
    }

    func activates(_ pointer: CGPoint) -> Bool {
        contains(pointer, in: activationRegions)
    }

    func retains(_ pointer: CGPoint) -> Bool {
        contains(pointer, in: retentionRegions)
    }

    private func contains(_ pointer: CGPoint, in regions: [CGRect]) -> Bool {
        guard (monitorFrame.minX ..< monitorFrame.maxX).contains(pointer.x),
              pointer.y > monitorFrame.minY, pointer.y <= monitorFrame.maxY
        else { return false }
        return regions.contains {
            !$0.isEmpty && ($0.minX ... $0.maxX).contains(pointer.x) && ($0.minY ... $0.maxY).contains(pointer.y)
        }
    }
}

struct WorkspaceBarAutoHideState: ~Copyable {
    private struct Presentation {
        var isVisible = false
        var isPinned = false
    }

    private(set) var targets: [WorkspaceBarAutoHideTarget] = []
    private var presentations: [Presentation] = []
    private(set) var revealed: Set<Monitor.ID> = []

    mutating func replaceTargets(_ targets: [WorkspaceBarAutoHideTarget]) {
        self.targets = targets
        presentations.removeAll(keepingCapacity: true)
        presentations.append(contentsOf: repeatElement(Presentation(), count: targets.count))
    }

    mutating func setPresentation(at index: Int, isVisible: Bool, isPinned: Bool) {
        presentations[index] = Presentation(isVisible: isVisible, isPinned: isPinned)
    }

    func isVisible(on id: Monitor.ID) -> Bool? {
        guard let index = targets.firstIndex(where: { $0.id == id }) else { return nil }
        return presentations[index].isVisible
    }

    func desired(pointer: CGPoint) -> Set<Monitor.ID> {
        var desired: Set<Monitor.ID> = []
        for index in targets.indices {
            let target = targets[index]
            let presentation = presentations[index]
            if target.activates(pointer)
                || ((revealed.contains(target.id) || presentation.isVisible)
                    && (presentation.isPinned || target.retains(pointer)))
            {
                desired.insert(target.id)
            }
        }
        return desired
    }

    mutating func update(pointer: CGPoint) {
        revealed = desired(pointer: pointer)
    }

    mutating func setRevealed(_ isRevealed: Bool, for id: Monitor.ID) {
        if isRevealed {
            revealed.insert(id)
        } else {
            revealed.remove(id)
        }
    }

    mutating func reset() {
        revealed = []
    }
}

@MainActor
final class WorkspaceBarAutoHideDelays {
    var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    private(set) var pending: [Monitor.ID: (revealing: Bool, task: Task<Void, Never>)] = [:]

    var pendingIds: some Collection<Monitor.ID> {
        pending.keys
    }

    func schedule(
        revealing: Bool,
        for id: Monitor.ID,
        afterMilliseconds milliseconds: Double,
        fire: @escaping @MainActor () -> Void
    ) {
        guard pending[id]?.revealing != revealing else { return }
        cancel(id)
        let sleep = sleep
        let task = Task { [weak self] in
            do { try await sleep(.milliseconds(Int64(milliseconds.rounded()))) } catch { return }
            guard let self, !Task.isCancelled else { return }
            pending[id] = nil
            fire()
        }
        pending[id] = (revealing, task)
    }

    func cancel(_ id: Monitor.ID) {
        pending.removeValue(forKey: id)?.task.cancel()
    }

    func cancelAll() {
        for entry in pending.values {
            entry.task.cancel()
        }
        pending = [:]
    }
}
