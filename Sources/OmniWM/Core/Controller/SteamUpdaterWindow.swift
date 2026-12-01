// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics

@MainActor
final class SteamUpdaterWindow {
    nonisolated static let bundleId = "com.valvesoftware.steam"

    struct Bootstrap {
        let visibleUpdater: () -> (window: SteamUpdaterWindow, frame: CGRect)?
    }

    struct VisibilityOperations {
        let isHidden: () -> Bool?
        let canHide: () -> Bool
        let setHidden: (Bool) -> Void
        let observe: (Bool, @escaping @MainActor @Sendable () -> Void) -> () -> Void
    }

    let token: WindowToken
    private let visibility: VisibilityOperations
    private let confirmationTimeout: Duration
    private var wantsHidden = false
    private var ownsHide = false
    private var hideInFlight = false
    private var retirementDeadline: ContinuousClock.Instant?
    private var visibilityTask: Task<Void, Never>?

    init(token: WindowToken, visibility: VisibilityOperations, confirmationTimeout: Duration = .seconds(1)) {
        self.token = token
        self.visibility = visibility
        self.confirmationTimeout = confirmationTimeout
    }

    convenience init(application: NSRunningApplication, token: WindowToken) {
        self.init(token: token, visibility: VisibilityOperations(
            isHidden: { application.isTerminated ? nil : application.isHidden },
            canHide: { !Self.hasRunningClient && Self.visibleWindow(for: token.pid)?.token == token },
            setHidden: { hidden in
                if hidden { _ = application.hide() } else { _ = application.unhide() }
            },
            observe: { hidden, changed in
                WorkspaceEventObservation.observeApplicationVisibility(pid: token.pid, hidden: hidden, changed: changed)
            }
        ))
    }

    var isTerminated: Bool {
        visibility.isHidden() == nil
    }

    static var hasRunningClient: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam.helper")
            .contains { !$0.isTerminated }
    }

    static func bootstrap(for pid: pid_t) -> Bootstrap? {
        guard let application = NSRunningApplication(processIdentifier: pid),
              application.bundleIdentifier == bundleId,
              application.executableURL?.lastPathComponent == "steam_osx",
              application.activationPolicy == .regular, !application.isTerminated, !hasRunningClient
        else { return nil }
        return Bootstrap {
            guard !application.isHidden, let window = visibleWindow(for: pid) else { return nil }
            return (SteamUpdaterWindow(application: application, token: window.token), window.frame)
        }
    }

    static func visibleWindow(for pid: pid_t) -> (token: WindowToken, frame: CGRect)? {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        let ordinaryWindows = windows.filter {
            $0[kCGWindowOwnerPID as String] as? pid_t == pid
                && $0[kCGWindowLayer as String] as? Int == 0
                && ($0[kCGWindowAlpha as String] as? Double ?? 0) > 0
        }
        guard ordinaryWindows.count == 1, let window = ordinaryWindows.first,
              let id = window[kCGWindowNumber as String] as? CGWindowID, id > 0,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
              frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.width.isFinite, frame.height.isFinite, !frame.isEmpty
        else { return nil }
        return (WindowToken(pid: pid, windowId: Int(id)), ScreenCoordinateSpace.toAppKit(rect: frame))
    }

    var windowDisappeared: Bool {
        guard !ownsHide, !hideInFlight, visibility.isHidden() == false else { return false }
        guard let windows = CGWindowListCopyWindowInfo(
            .optionIncludingWindow, CGWindowID(token.windowId)
        ) as? [[String: Any]] else { return false }
        return !windows.contains {
            $0[kCGWindowOwnerPID as String] as? pid_t == token.pid
                && $0[kCGWindowNumber as String] as? Int == token.windowId
        }
    }

    @discardableResult
    func setWorkspaceVisible(_ visible: Bool) -> Task<Void, Never>? {
        wantsHidden = !visible
        if visibilityTask == nil, needsVisibilityChange {
            visibilityTask = Task {
                defer { visibilityTask = nil }
                await applyVisibility()
            }
        }
        return visibilityTask
    }

    func beginRetirement() -> Bool {
        wantsHidden = false
        return (ownsHide || hideInFlight) && !isTerminated
    }

    func restoreForRetirement(deadline: ContinuousClock.Instant) async -> Bool {
        retirementDeadline = deadline
        defer { retirementDeadline = nil }
        await visibilityTask?.value
        await setWorkspaceVisible(true)?.value
        return !ownsHide || visibility.isHidden() != true
    }

    private var needsVisibilityChange: Bool {
        guard let isHidden = visibility.isHidden() else { return false }
        return wantsHidden ? !isHidden : ownsHide
    }

    private func applyVisibility() async {
        var retriedUnhide = false
        while needsVisibilityChange, !Task.isCancelled {
            if let retirementDeadline, ContinuousClock.now >= retirementDeadline { return }
            let hidden = wantsHidden
            if hidden {
                guard await canHideWhenOnScreen() else { return }
                hideInFlight = true
                retriedUnhide = false
            }
            let confirmationDeadline = ContinuousClock.now + confirmationTimeout
            let limit = min(confirmationDeadline, retirementDeadline ?? confirmationDeadline)
            let confirmed = await requestVisibility(hidden: hidden, until: limit)
            hideInFlight = false
            if confirmed { ownsHide = hidden }
            if !confirmed, wantsHidden == hidden {
                guard !hidden, !retriedUnhide else { return }
                retriedUnhide = true
            }
        }
    }

    private func canHideWhenOnScreen() async -> Bool {
        if visibility.canHide() { return true }
        do { try await Task.sleep(for: confirmationTimeout) } catch { return false }
        return wantsHidden && visibility.isHidden() == false && visibility.canHide()
    }

    private func requestVisibility(hidden: Bool, until deadline: ContinuousClock.Instant) async -> Bool {
        let (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let stopObserving = visibility.observe(hidden) { continuation.yield(()) }
        defer {
            stopObserving()
            continuation.finish()
        }
        visibility.setHidden(hidden)
        if let current = visibility.isHidden(), current != hidden, ContinuousClock.now < deadline {
            let timeout = Task {
                try? await Task.sleep(until: deadline, clock: .continuous)
                continuation.finish()
            }
            defer { timeout.cancel() }
            for await _ in changes {
                guard let current = visibility.isHidden(), current != hidden else { break }
            }
        }
        return visibility.isHidden() == hidden
    }
}

extension LayoutRefreshController {
    func reconcileSteamUpdaterWindow(snapshot: AXManager.FullRescanEnumerationSnapshot) -> Set<WorkspaceDescriptor.ID> {
        guard let controller else { return [] }
        let manager = controller.workspaceManager
        var affected: Set<WorkspaceDescriptor.ID> = []

        if let updater = steamUpdaterWindow {
            let pid = updater.token.pid
            let hasAX = snapshot.successfullyEnumeratedPIDs.contains(pid) || snapshot.windows.contains { $0.pid == pid }
            let entry = manager.entry(for: updater.token)
            guard hasAX || entry == nil || updater.isTerminated
                || SteamUpdaterWindow.hasRunningClient || updater.windowDisappeared
            else { return [] }
            if let entry { affected.insert(entry.workspaceId) }
            retireSteamUpdaterWindow()
        }

        if pendingSteamUpdaterRestoration != nil {
            retireSteamUpdaterWindow()
            return affected
        }

        for pid in snapshot.failedPIDs {
            guard let bootstrap = steamBootstrapForPID(pid),
                  !snapshot.windows.contains(where: { $0.pid == pid }), manager.entries(forPid: pid).isEmpty,
                  let (window, frame) = bootstrap.visibleUpdater(),
                  snapshot.exactWindowIds?.contains(window.token.windowId) != false,
                  let monitor = controller.placementResolver.monitorForAppKitFrame(frame),
                  let workspace = manager.activeWorkspaceOrFirst(on: monitor.id),
                  manager.addSteamUpdaterWindow(window.token, to: workspace.id, frame: frame)
            else { continue }
            steamUpdaterWindow = window
            controller.axEventHandler.cancelCGSWindowAdmission(windowId: UInt32(window.token.windowId))
            affected.insert(workspace.id)
            break
        }
        return affected
    }

    func reconcileSteamUpdaterVisibility(activeWorkspaceIds: Set<WorkspaceDescriptor.ID>) {
        guard let updater = steamUpdaterWindow,
              let workspace = controller?.workspaceManager.workspace(for: updater.token)
        else { return }
        updater.setWorkspaceVisible(activeWorkspaceIds.contains(workspace))
    }

    @discardableResult
    func retireSteamUpdaterWindow() -> Task<Void, Never>? {
        if let updater = steamUpdaterWindow {
            steamUpdaterWindow = nil
            if updater.beginRetirement() {
                pendingSteamUpdaterRestoration = (updater, nil)
            }
            controller?.workspaceManager.removeWindow(pid: updater.token.pid, windowId: updater.token.windowId)
        }
        guard let pending = pendingSteamUpdaterRestoration else { return nil }
        if let task = pending.task { return task }

        let deadline = ContinuousClock.now + .seconds(2)
        let task = Task { [weak self, updater = pending.updater] in
            if await updater.restoreForRetirement(deadline: deadline) {
                self?.pendingSteamUpdaterRestoration = nil
            } else {
                self?.pendingSteamUpdaterRestoration?.task = nil
                Log.ax
                    .error(
                        "Steam updater restoration timed out: pid=\(updater.token.pid) window=\(updater.token.windowId)"
                    )
            }
        }
        pendingSteamUpdaterRestoration?.task = task
        return task
    }
}
