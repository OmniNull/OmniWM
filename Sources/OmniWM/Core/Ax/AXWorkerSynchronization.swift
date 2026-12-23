// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Dispatch
import Foundation

final class LockedWindowIdSet: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: Set<Int> = []
    private var hardSuppressedIds: Set<Int> = []
    private var hardSuppressed = false

    func insert(_ id: Int) {
        lock.lock()
        ids.insert(id)
        lock.unlock()
    }

    func remove(_ id: Int) {
        lock.lock()
        ids.remove(id)
        lock.unlock()
    }

    func contains(_ id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return hardSuppressed || hardSuppressedIds.contains(id) || ids.contains(id)
    }

    func setHardSuppressed(_ hardSuppressed: Bool) {
        lock.lock()
        self.hardSuppressed = hardSuppressed
        lock.unlock()
    }

    func setHardSuppressed(_ suppressed: Bool, for id: Int) {
        lock.lock()
        if suppressed {
            hardSuppressedIds.insert(id)
        } else {
            hardSuppressedIds.remove(id)
        }
        lock.unlock()
    }

    func isHardSuppressed(for id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return hardSuppressed || hardSuppressedIds.contains(id)
    }

    func moveIfPresent(from oldId: Int, to newId: Int) {
        lock.lock()
        if oldId != newId, ids.remove(oldId) != nil {
            ids.insert(newId)
        }
        if oldId != newId, hardSuppressedIds.remove(oldId) != nil {
            hardSuppressedIds.insert(newId)
        }
        lock.unlock()
    }

    func retainOnly(_ retainedIds: Set<Int>) {
        lock.lock()
        ids.formIntersection(retainedIds)
        hardSuppressedIds.formIntersection(retainedIds)
        lock.unlock()
    }
}

final class LockedWindowGenerationMap: @unchecked Sendable {
    private let lock = NSLock()
    private var nextGeneration: UInt64 = 1
    private var generations: [Int: UInt64] = [:]

    func nextGeneration(for id: Int) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        let generation = nextGeneration
        nextGeneration &+= 1
        generations[id] = generation
        return generation
    }

    func isCurrent(_ generation: UInt64, for id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generations[id] == generation
    }

    func invalidateAndRemove(_ id: Int) {
        lock.lock()
        nextGeneration &+= 1
        generations.removeValue(forKey: id)
        lock.unlock()
    }

    func invalidateAndMoveValue(from oldId: Int, to newId: Int) {
        lock.lock()
        let generation = nextGeneration
        nextGeneration &+= 1
        if oldId != newId {
            generations.removeValue(forKey: oldId)
        }
        generations[newId] = generation
        lock.unlock()
    }

    func retainOnly(_ retainedIds: Set<Int>) {
        lock.lock()
        generations = generations.filter { retainedIds.contains($0.key) }
        lock.unlock()
    }
}

final class LockedEnhancedUIStateMap: @unchecked Sendable {
    private struct State {
        var enabled: Bool?
        var expiresAt: ContinuousClock.Instant?
        var activation: UInt64 = 0
    }

    static let shared = LockedEnhancedUIStateMap()

    static let disabledStateLifetime: Duration = .seconds(1)

    private let clock: @Sendable () -> ContinuousClock.Instant
    private let lock = NSLock()
    private var statesByPid: [pid_t: State] = [:]

    init(clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.clock = clock
    }

    func state(for pid: pid_t) -> Bool? {
        observation(for: pid).enabled
    }

    func observation(for pid: pid_t, continuingDisabledHold: Bool = false) -> (enabled: Bool?, activation: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard let state = statesByPid[pid] else {
            statesByPid[pid] = State()
            return (nil, 0)
        }
        if let expiresAt = state.expiresAt {
            guard clock() < expiresAt else { return (nil, state.activation) }
            if continuingDisabledHold { return (false, state.activation) }
        }
        return (state.enabled, state.activation)
    }

    @discardableResult
    func store(_ enabled: Bool, for pid: pid_t, observedAt activation: UInt64? = nil) -> Bool {
        let expiresAt = enabled ? nil : clock().advanced(by: Self.disabledStateLifetime)
        lock.lock()
        defer { lock.unlock() }
        let state = statesByPid[pid] ?? State()
        if !enabled {
            guard state.enabled != true, activation == nil || activation == state.activation else { return false }
        }
        statesByPid[pid] = State(enabled: enabled, expiresAt: expiresAt, activation: state.activation)
        return true
    }

    func invalidate(_ pid: pid_t) {
        lock.lock()
        statesByPid.removeValue(forKey: pid)
        lock.unlock()
    }

    func invalidateDisabled(_ pid: pid_t) {
        lock.lock()
        defer { lock.unlock() }
        guard var state = statesByPid[pid] else { return }
        state.activation &+= 1
        if state.enabled == false {
            state.enabled = nil
        }
        statesByPid[pid] = state
    }
}

final class LockedClosingFrameGenerationMap: @unchecked Sendable {
    private let lock = NSLock()
    private var nextGeneration: UInt64 = 1
    private var generations: [UUID: (windowId: Int, generation: UInt64)] = [:]

    func nextGeneration(for animationId: UUID, windowId: Int) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        let generation = nextGeneration
        nextGeneration &+= 1
        generations[animationId] = (windowId: windowId, generation: generation)
        return generation
    }

    func isCurrent(_ generation: UInt64, for animationId: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generations[animationId]?.generation == generation
    }

    func removeIfCurrent(_ generation: UInt64, for animationId: UUID) {
        lock.lock()
        if generations[animationId]?.generation == generation {
            generations.removeValue(forKey: animationId)
        }
        lock.unlock()
    }

    func invalidateAll() {
        lock.lock()
        nextGeneration &+= 1
        generations.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    func invalidate(for windowId: Int) {
        lock.lock()
        generations = generations.filter { $0.value.windowId != windowId }
        lock.unlock()
    }
}

final class LockedGenerationEpoch: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0

    func advance() -> UInt64 {
        lock.lock()
        generation &+= 1
        let currentGeneration = generation
        lock.unlock()
        return currentGeneration
    }

    func isCurrent(_ expectedGeneration: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == expectedGeneration
    }

    func current() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func performIfCurrent<T>(
        _ expectedGeneration: UInt64,
        _ body: () throws -> T
    ) rethrows -> T? {
        lock.lock()
        defer { lock.unlock() }
        guard generation == expectedGeneration else { return nil }
        return try body()
    }
}
