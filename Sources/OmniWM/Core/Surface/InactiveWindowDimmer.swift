// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct InactiveWindowDimmer {
    private enum FocusAnchor: Equatable {
        case unknown
        case paused
        case bright(WindowToken)
    }

    private enum Incarnation {
        case same
        case other
        case unknown
    }

    private struct Window {
        var pid: pid_t
        var start: UInt64
        var applied: Float = 0
        var desired: Float = 0
        var seen: UInt32 = 0
        var eligible = false
        var persisted = false
        var uncertain = false
        var held = false

        var isVerified: Bool {
            start != InactiveDimmingSystem.unknownProcessStart
        }

        var needsWrite: Bool {
            !held && (uncertain || desired != applied) && (desired == 0 || persisted && isVerified)
        }

        var isSettled: Bool {
            !eligible && !held && !uncertain && applied == 0
        }

        mutating func observe(eligible: Bool, in pass: UInt32) {
            seen = pass
            self.eligible = eligible
        }

        mutating func depart() -> Bool {
            eligible = false
            desired = 0
            held = false
            return applied != 0 || uncertain
        }

        mutating func settle(succeeded: Bool) {
            if succeeded { applied = desired }
            uncertain = !succeeded
        }
    }

    var system: InactiveDimmingSystem
    private(set) var isEngaged = false
    private(set) var needsEligibility = false
    private(set) var needsFocus = false
    private(set) var isAwaitingRecords = false
    private(set) var recordsRevision: UInt64 = 0
    private var awaitedRecordsRevision: UInt64 = 0
    private(set) var failureCount = 0
    var recordsSave: Task<Void, Never>?
    private var configuration = InactiveDimmingConfiguration()
    private var windows: [UInt32: Window] = [:]
    private(set) var pass: UInt32 = 0
    private var anchor = FocusAnchor.unknown
    private var lastAppFocus = FocusAnchor.unknown
    private var anchorVisible = false
    private var connection: Int32?
    private var reportedMissingSymbol = false
    private var passDims = false
    private var recordsChanged = false
    private var eligibility = InactiveDimmingEligibility()
    private var batchIds: [UInt32] = []
    private var batchLevels: [Float] = []
    private var batchIndices: [Dictionary<UInt32, Window>.Index] = []
    private var scratchIds: [UInt32] = []

    init(system: InactiveDimmingSystem) {
        self.system = system
    }

    var isDirty: Bool {
        needsEligibility || needsFocus
    }

    var wantsDimming: Bool {
        configuration.dimsAnyDisplay && system.setWindowListBrightness != nil
    }

    mutating func configure(_ configuration: InactiveDimmingConfiguration) {
        if configuration.dimsAnyDisplay, system.setWindowListBrightness == nil, !reportedMissingSymbol {
            reportedMissingSymbol = true
            FallbackFiringRecorder.shared.note(.skylight, "SLSSetWindowListBrightness.missing")
            Log.reconcile.error("Dim Inactive Windows is unavailable: SkyLight has no SLSSetWindowListBrightness")
        }
        guard configuration != self.configuration else { return }
        self.configuration = configuration
        isEngaged = wantsDimming || !windows.isEmpty
        needsEligibility = needsEligibility || isEngaged
    }

    mutating func noteEligibilityChanged() {
        needsEligibility = true
    }

    mutating func noteFocusChanged() {
        needsFocus = true
    }

    mutating func reseedFocus() {
        lastAppFocus = .unknown
        needsFocus = true
    }

    mutating func beginAwaitingRecords() -> UInt64? {
        guard isAwaitingRecords, recordsRevision > awaitedRecordsRevision else { return nil }
        awaitedRecordsRevision = recordsRevision
        return recordsRevision
    }

    @MainActor
    mutating func reconcile(manager: WorkspaceManager, settings: SettingsStore, suspended: Bool) {
        let eligibility = needsEligibility
        needsEligibility = false
        needsFocus = false
        let persisted = isAwaitingRecords && settings.runtimeState.hasPersisted(through: recordsRevision)
        if persisted { markRecordsPersisted() }
        passDims = wantsDimming
        guard passDims || !windows.isEmpty else {
            isEngaged = false
            return
        }
        if eligibility || !passDims {
            reconcileEligibility(manager: manager, journal: settings.runtimeState, suspended: suspended)
        } else {
            let focus = focusAnchor(manager, suspended: suspended)
            if persisted {
                anchor = focus
                beginBatch()
                retargetAll()
                submitBatch()
            } else if focus != anchor {
                retarget(to: focus)
            }
        }
        isEngaged = passDims || !windows.isEmpty
    }

    @MainActor
    private mutating func reconcileEligibility(manager: WorkspaceManager, journal: RuntimeStateStore, suspended: Bool) {
        pass &+= 1
        eligibility.prepare(manager, configuration: configuration)
        recordsChanged = false
        anchorVisible = false
        manager.windowQueries.forEachEntry(&self) { dimmer, entry in
            let (visible, eligible) = dimmer.eligibility.classify(entry)
            dimmer.observe(entry.token, visible: visible, eligible: dimmer.passDims && eligible)
        }
        if !anchorVisible, case .bright = lastAppFocus { lastAppFocus = .unknown }
        anchor = passDims ? focusAnchor(manager, suspended: suspended) : .paused
        verifyDepartedWindows()
        if recordsChanged { saveRecords(journal) }
        beginBatch()
        retargetAll()
        submitBatch()
        if removeSettledWindows(keepingSeen: passDims) { saveRecords(journal) }
    }

    private mutating func observe(_ token: WindowToken, visible: Bool, eligible: Bool) {
        guard let id = UInt32(exactly: token.windowId) else { return }
        if visible, lastAppFocus == .bright(token) { anchorVisible = true }
        if let index = windows.index(forKey: id) {
            if windows.values[index].pid != token.pid {
                replaceWindow(at: index, pid: token.pid)
            } else if windows.values[index].held {
                adoptHeldWindow(at: index)
            } else if eligible, !windows.values[index].isVerified {
                verifyStart(at: index)
            }
            windows.values[index].observe(eligible: eligible, in: pass)
        } else if eligible {
            windows[id] = Window(pid: token.pid, start: system.processStart(token.pid), seen: pass, eligible: true)
            recordsChanged = true
        }
    }

    private mutating func replaceWindow(at index: Dictionary<UInt32, Window>.Index, pid: pid_t) {
        windows.values[index] = Window(pid: pid, start: system.processStart(pid))
        recordsChanged = true
    }

    private mutating func adoptHeldWindow(at index: Dictionary<UInt32, Window>.Index) {
        switch incarnation(of: windows.values[index]) {
        case .same: windows.values[index].held = false
        case .other: replaceWindow(at: index, pid: windows.values[index].pid)
        case .unknown: break
        }
    }

    private mutating func verifyStart(at index: Dictionary<UInt32, Window>.Index) {
        let start = system.processStart(windows.values[index].pid)
        guard start != InactiveDimmingSystem.unknownProcessStart else { return }
        windows.values[index].start = start
        windows.values[index].persisted = false
        recordsChanged = true
    }

    private mutating func retarget(to focus: FocusAnchor) {
        let previous = anchor
        anchor = focus
        beginBatch()
        if case let .bright(old) = previous, case let .bright(new) = focus {
            retarget(old)
            retarget(new)
        } else {
            retargetAll()
        }
        submitBatch()
    }

    private mutating func retarget(_ token: WindowToken) {
        guard let id = UInt32(exactly: token.windowId), let index = windows.index(forKey: id),
              windows.values[index].pid == token.pid
        else { return }
        retarget(at: index)
    }

    private mutating func retargetAll() {
        var index = windows.startIndex
        while index != windows.endIndex {
            retarget(at: index)
            windows.formIndex(after: &index)
        }
    }

    private mutating func retarget(at index: Dictionary<UInt32, Window>.Index) {
        let id = windows.keys[index]
        var desired: Float = 0
        if windows.values[index].eligible, case let .bright(token) = anchor,
           token.windowId != Int(id) || token.pid != windows.values[index].pid
        {
            desired = configuration.level
        }
        windows.values[index].desired = desired
        guard windows.values[index].needsWrite else { return }
        batchIds.append(id)
        batchLevels.append(desired)
        batchIndices.append(index)
    }

    private mutating func beginBatch() {
        batchIds.removeAll(keepingCapacity: true)
        batchLevels.removeAll(keepingCapacity: true)
        batchIndices.removeAll(keepingCapacity: true)
    }

    private mutating func submitBatch() {
        guard !batchIds.isEmpty else { return }
        let error = callSetBrightness()
        let succeeded = error == .success
        for position in batchIndices.indices {
            windows.values[batchIndices[position]].settle(succeeded: succeeded)
        }
        guard !succeeded else { return }
        needsEligibility = true
        noteFailure("SLSSetWindowListBrightness.error\(error.rawValue)", windows: batchIds.count)
    }

    private mutating func callSetBrightness() -> CGError {
        guard let setBrightness = system.setWindowListBrightness else { return .cannotComplete }
        let cid = connection ?? system.mainConnection()
        connection = cid
        return batchIds.withUnsafeBufferPointer { ids in
            batchLevels.withUnsafeBufferPointer { levels in
                setBrightness(cid, ids.baseAddress!, levels.baseAddress!, ids.count)
            }
        }
    }
}

extension InactiveWindowDimmer {
    @MainActor
    static func recover(_ journal: RuntimeStateStore, system: @autoclosure () -> InactiveDimmingSystem = .live) {
        guard !journal.inactiveDimmingRecords.isEmpty else { return }
        var dimmer = InactiveWindowDimmer(system: system())
        dimmer.replayRecords(journal: journal)
    }

    @MainActor
    mutating func replayRecords(journal: RuntimeStateStore) {
        for record in journal.inactiveDimmingRecords where windows[record.windowId] == nil {
            windows[record.windowId] = Window(
                pid: record.pid, start: record.start, persisted: true, uncertain: true, held: true
            )
        }
        retryUnresolvedRestores(journal: journal)
    }

    @MainActor
    mutating func retryUnresolvedRestores(journal: RuntimeStateStore) {
        defer { isEngaged = wantsDimming || !windows.isEmpty }
        scratchIds.removeAll(keepingCapacity: true)
        var index = windows.startIndex
        while index != windows.endIndex {
            if windows.values[index].held { scratchIds.append(windows.keys[index]) }
            windows.formIndex(after: &index)
        }
        guard !scratchIds.isEmpty else { return }
        guard system.setWindowListBrightness != nil, let owners = system.windowOwners(Set(scratchIds)) else {
            noteFailure("inactiveDimming.replayUnverified", windows: scratchIds.count)
            return
        }
        for position in scratchIds.indices {
            guard let index = windows.index(forKey: scratchIds[position]) else { continue }
            windows.values[index].held = false
            resolve(at: index, owners: owners)
        }
        beginBatch()
        retargetAll()
        submitBatch()
        _ = removeSettledWindows(keepingSeen: passDims)
        saveRecords(journal)
    }

    @MainActor
    mutating func restoreAll(journal: RuntimeStateStore) {
        needsEligibility = false
        needsFocus = false
        anchor = .unknown
        lastAppFocus = .unknown
        guard !windows.isEmpty else { return }
        pass &+= 1
        var index = windows.startIndex
        while index != windows.endIndex {
            windows.values[index].seen = 0
            windows.formIndex(after: &index)
        }
        verifyDepartedWindows()
        beginBatch()
        retargetAll()
        submitBatch()
        _ = removeSettledWindows(keepingSeen: false)
        saveRecords(journal)
        isEngaged = wantsDimming || !windows.isEmpty
    }

    mutating func noteRecordsUnsaved() {
        noteFailure("inactiveDimming.recordsUnsaved", windows: windows.count)
    }

    @MainActor
    private mutating func verifyDepartedWindows() {
        scratchIds.removeAll(keepingCapacity: true)
        var index = windows.startIndex
        while index != windows.endIndex {
            if windows.values[index].seen != pass, windows.values[index].depart() {
                scratchIds.append(windows.keys[index])
            }
            windows.formIndex(after: &index)
        }
        guard !scratchIds.isEmpty else { return }
        let owners = system.windowOwners(Set(scratchIds))
        for position in scratchIds.indices {
            guard let index = windows.index(forKey: scratchIds[position]) else { continue }
            if let owners {
                resolve(at: index, owners: owners)
            } else {
                windows.values[index].held = true
            }
        }
    }

    private mutating func resolve(at index: Dictionary<UInt32, Window>.Index, owners: [UInt32: pid_t]) {
        if owners[windows.keys[index]] == windows.values[index].pid {
            switch incarnation(of: windows.values[index]) {
            case .same: return
            case .unknown:
                windows.values[index].held = true
                return
            case .other: break
            }
        }
        windows.values[index].applied = 0
        windows.values[index].uncertain = false
    }

    private func incarnation(of window: Window) -> Incarnation {
        guard window.isVerified else { return .other }
        let start = system.processStart(window.pid)
        if start == InactiveDimmingSystem.unknownProcessStart { return .unknown }
        return start == window.start ? .same : .other
    }

    private mutating func removeSettledWindows(keepingSeen: Bool) -> Bool {
        scratchIds.removeAll(keepingCapacity: true)
        var index = windows.startIndex
        while index != windows.endIndex {
            if windows.values[index].isSettled, !keepingSeen || windows.values[index].seen != pass {
                scratchIds.append(windows.keys[index])
            }
            windows.formIndex(after: &index)
        }
        for position in scratchIds.indices {
            windows.removeValue(forKey: scratchIds[position])
        }
        return !scratchIds.isEmpty
    }

    @MainActor
    private mutating func saveRecords(_ journal: RuntimeStateStore) {
        var records: [InactiveDimmingRecord] = []
        records.reserveCapacity(windows.count)
        var index = windows.startIndex
        while index != windows.endIndex {
            records.append(InactiveDimmingRecord(
                windowId: windows.keys[index], pid: windows.values[index].pid, start: windows.values[index].start
            ))
            windows.formIndex(after: &index)
        }
        records.sort { $0.windowId < $1.windowId }
        journal.inactiveDimmingRecords = records
        recordsRevision = journal.latestRevision
        if journal.hasPersisted(through: recordsRevision) {
            markRecordsPersisted()
        } else {
            isAwaitingRecords = true
        }
    }

    private mutating func markRecordsPersisted() {
        isAwaitingRecords = false
        var index = windows.startIndex
        while index != windows.endIndex {
            windows.values[index].persisted = true
            windows.formIndex(after: &index)
        }
    }

    private mutating func noteFailure(_ reason: String, windows count: Int) {
        failureCount += 1
        FallbackFiringRecorder.shared.note(.skylight, reason)
        DiagnosticsEventRecorder.shared.recordLifecycle(name: "\(reason) windows=\(count)")
        let failures = failureCount
        guard failures & (failures - 1) == 0 else { return }
        Log.reconcile.error("Dim Inactive Windows: \(reason) for \(count) windows (failure \(failures))")
    }
}

extension InactiveWindowDimmer {
    @MainActor
    private mutating func focusAnchor(_ manager: WorkspaceManager, suspended: Bool) -> FocusAnchor {
        guard !suspended else { return .paused }
        let focus: FocusAnchor
        switch manager.nativeFocusOwner {
        case let .managed(token):
            if token.pid == eligibility.ownProcess { return continuity(manager) }
            focus = .bright(token)
        case let .external(identity):
            if let parent = identity.parentToken, parent == manager.focusSession.selectedManagedToken {
                focus = .bright(parent)
            } else if let owner = manager.activeNativeFullscreenFocusOwnerToken {
                focus = .bright(owner)
            } else {
                focus = .paused
            }
        case .ownedSurface:
            return continuity(manager)
        case .none:
            focus = .paused
        }
        lastAppFocus = focus
        return focus
    }

    @MainActor
    private mutating func continuity(_ manager: WorkspaceManager) -> FocusAnchor {
        if lastAppFocus == .unknown {
            lastAppFocus = if let token = manager.focusSession.selectedManagedToken,
                              token.pid != eligibility.ownProcess, eligibility.isVisible(token, in: manager)
            {
                .bright(token)
            } else {
                .paused
            }
        }
        return lastAppFocus
    }
}
