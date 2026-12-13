// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension WindowModel {
    @MainActor
    struct ReadView {
        private let model: WindowModel

        init(model: WindowModel) {
            self.model = model
        }

        var count: Int {
            model.entries.count
        }

        func handle(for token: WindowToken) -> WindowHandle? {
            model.handle(for: token)
        }

        func entry(for token: WindowToken) -> WindowState? {
            model.entry(for: token)
        }

        func entry(for handle: WindowHandle) -> WindowState? {
            model.entry(for: handle)
        }

        func entry(forPid pid: pid_t, windowId: Int) -> WindowState? {
            model.entry(forPid: pid, windowId: windowId)
        }

        func entry(forWindowId windowId: Int) -> WindowState? {
            model.entry(forWindowId: windowId)
        }

        func entry(
            forWindowId windowId: Int,
            inVisibleWorkspaces visibleIds: Set<WorkspaceDescriptor.ID>
        ) -> WindowState? {
            model.entry(forWindowId: windowId, inVisibleWorkspaces: visibleIds)
        }

        func entries(forPid pid: pid_t) -> [WindowState] {
            model.entries(forPid: pid)
        }

        func hasEntries(forPid pid: pid_t) -> Bool {
            model.hasEntries(forPid: pid)
        }

        func windows(in workspace: WorkspaceDescriptor.ID) -> [WindowState] {
            model.windows(in: workspace)
        }

        func tokens(in workspace: WorkspaceDescriptor.ID) -> [WindowToken] {
            model.tokens(in: workspace)
        }

        func forEachToken(in workspace: WorkspaceDescriptor.ID, _ body: (WindowToken) -> Void) {
            model.forEachToken(in: workspace, body)
        }

        func forEachToken(_ body: (WindowToken) -> Void) {
            model.forEachToken(body)
        }

        func collectStandardWindowTokens(into tokens: inout [WindowToken]) {
            model.collectStandardWindowTokens(into: &tokens)
        }

        func windowCount(in workspace: WorkspaceDescriptor.ID) -> Int {
            model.windowCount(in: workspace)
        }

        func tokens(in workspace: WorkspaceDescriptor.ID, mode: TrackedWindowMode) -> [WindowToken] {
            model.tokens(in: workspace, mode: mode)
        }

        func windows(in workspace: WorkspaceDescriptor.ID, mode: TrackedWindowMode) -> [WindowState] {
            model.windows(in: workspace, mode: mode)
        }

        func forEachWindow(
            in workspace: WorkspaceDescriptor.ID,
            mode: TrackedWindowMode,
            _ body: (borrowing WindowState) -> Void
        ) {
            for token in model.tokens(in: workspace, mode: mode) {
                if let entry = model.entry(for: token) {
                    body(entry)
                }
            }
        }

        func forEachWindowForLayoutSnapshot(
            in workspace: WorkspaceDescriptor.ID,
            mode: TrackedWindowMode,
            _ body: (borrowing WindowState) -> Void
        ) {
            model.forEachWindowForLayoutSnapshot(in: workspace, mode: mode, body)
        }

        func firstToken(
            in workspace: WorkspaceDescriptor.ID,
            mode: TrackedWindowMode,
            where predicate: (borrowing WindowState) -> Bool
        ) -> WindowToken? {
            for token in model.tokens(in: workspace, mode: mode) where model.withEntry(token, predicate) == true {
                return token
            }
            return nil
        }

        func allEntries() -> [WindowState] {
            model.allEntries()
        }

        func containsEntry(where predicate: (borrowing WindowState) -> Bool) -> Bool {
            model.containsEntry(where: predicate)
        }

        func forEachEntry<Visitor>(_ visitor: inout Visitor, _ visit: (inout Visitor, borrowing WindowState) -> Void) {
            model.forEachEntry(&visitor, visit)
        }

        func reconcileWindowSnapshots() -> [ReconcileWindowSnapshot] {
            model.reconcileWindowSnapshots()
        }

        func allEntries(mode: TrackedWindowMode) -> [WindowState] {
            model.allEntries(mode: mode)
        }

        func workspace(for token: WindowToken) -> WorkspaceDescriptor.ID? {
            model.workspace(for: token)
        }

        func withEntry<Result>(_ token: WindowToken, _ read: (borrowing WindowState) -> Result) -> Result? {
            model.withEntry(token, read)
        }

        func tiledAdmission(of token: WindowToken, in workspace: WorkspaceDescriptor.ID) -> UInt64? {
            model.withEntry(token) { $0.workspaceId == workspace && $0.mode == .tiling ? $0.admission : nil } ?? nil
        }

        func withEntry<Result>(forWindowId windowId: Int, _ read: (borrowing WindowState) -> Result) -> Result? {
            model.withEntry(forWindowId: windowId, read)
        }

        func mode(for token: WindowToken) -> TrackedWindowMode? {
            model.mode(for: token)
        }

        func lifecyclePhase(for token: WindowToken) -> WindowLifecyclePhase? {
            model.lifecyclePhase(for: token)
        }

        func observedState(for token: WindowToken) -> ObservedWindowState? {
            model.observedState(for: token)
        }

        func desiredState(for token: WindowToken) -> DesiredWindowState? {
            model.desiredState(for: token)
        }

        func restoreIntent(for token: WindowToken) -> RestoreIntent? {
            model.restoreIntent(for: token)
        }

        func managedReplacementMetadata(for token: WindowToken) -> ManagedReplacementMetadata? {
            model.managedReplacementMetadata(for: token)
        }

        func floatingState(for token: WindowToken) -> FloatingState? {
            model.floatingState(for: token)
        }

        func manualLayoutOverride(for token: WindowToken) -> ManualWindowOverride? {
            model.manualLayoutOverride(for: token)
        }

        func admissionHints(for token: WindowToken) -> ManagedWindowAdmissionHints? {
            model.admissionHints(for: token)
        }

        func hiddenState(for token: WindowToken) -> HiddenState? {
            model.hiddenState(for: token)
        }

        func isHiddenInCorner(_ token: WindowToken) -> Bool {
            model.isHiddenInCorner(token)
        }

        func layoutReason(for token: WindowToken) -> LayoutReason {
            model.layoutReason(for: token)
        }

        func isNativeFullscreenSuspended(_ token: WindowToken) -> Bool {
            model.isNativeFullscreenSuspended(token)
        }

        func cachedConstraints(for token: WindowToken, maxAge: TimeInterval = 5.0) -> WindowSizeConstraints? {
            model.cachedConstraints(for: token, maxAge: maxAge)
        }

        func observedSizeEvidence(for token: WindowToken) -> ObservedSizeEvidence? {
            model.observedSizeEvidence(for: token)
        }
    }
}

extension WindowModel {
    static func visitEntries<Visitor>(
        _ entries: inout [WindowToken: WindowState],
        _ visitor: inout Visitor,
        _ visit: (inout Visitor, borrowing WindowState) -> Void
    ) {
        func visitEntry(_ entry: inout WindowState) {
            visit(&visitor, entry)
        }
        var index = entries.startIndex
        while index != entries.endIndex {
            visitEntry(&entries.values[index])
            entries.formIndex(after: &index)
        }
    }

    static func scanStandardWindowTokens(
        _ entries: inout [WindowToken: WindowState], into tokens: inout [WindowToken]
    ) {
        func isStandard(_ entry: inout WindowState) -> Bool {
            entry.layoutReason == .standard
        }
        tokens.removeAll(keepingCapacity: true)
        tokens.reserveCapacity(entries.count)
        var index = entries.startIndex
        while index != entries.endIndex {
            if isStandard(&entries.values[index]) { tokens.append(entries.keys[index]) }
            entries.formIndex(after: &index)
        }
    }
}
