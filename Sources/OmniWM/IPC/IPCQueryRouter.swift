// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMAutomation
import OmniWMExternalClaims
import OmniWMIPC

@MainActor
final class IPCQueryRouter {
    let controller: WMController
    private let appVersion: String?
    private let sessionToken: String
    var windowBoundsProvider: ([UInt32]) -> [UInt32: CGRect] = { SkyLight.shared.getWindowBounds($0) }
    var windowOrderedInProvider: (UInt32) -> Bool? = { SkyLight.shared.isWindowOrderedIn($0) }

    init(
        controller: WMController,
        appVersion: String? = Bundle.main.appVersion,
        sessionToken: String
    ) {
        self.controller = controller
        self.appVersion = appVersion
        self.sessionToken = sessionToken
    }

    func pingResult() -> IPCPingResult {
        IPCPingResult()
    }

    nonisolated static func versionResult(
        appVersion: String?,
        executableSHA256: String?
    ) -> IPCVersionResult {
        IPCVersionResult(
            protocolVersion: OmniWMIPCProtocol.version,
            appVersion: appVersion,
            gitHash: OmniWMBuildInfo.gitHash,
            buildConfiguration: OmniWMBuildInfo.configuration,
            executableSHA256: executableSHA256
        )
    }

    func shellWidgetsResult() -> IPCShellWidgetsQueryResult {
        let report = controller.workspaceBarManager.shellHost?.widgetReport ?? .empty
        return IPCShellWidgetsQueryResult(
            profile: report.profile,
            widgets: report.widgets.map {
                IPCShellWidget(
                    name: $0.name, source: $0.source, state: $0.state.rawValue,
                    error: $0.error, problems: $0.problems, placements: $0.placements
                )
            },
            problems: report.problems
        )
    }

    func workspaceBarResult() -> IPCWorkspaceBarQueryResult {
        let monitors = controller.workspaceManager.monitors.map { monitor in
            let resolved = controller.settings.workspaceBar.resolved(for: monitor)
            let isVisible = controller.isWorkspaceBarVisible(on: monitor, resolved: resolved)
            let geometry = WorkspaceBarGeometry.resolve(
                monitor: monitor,
                resolved: resolved,
                isVisible: isVisible
            )
            let projection = controller.workspaceBarProjection(
                for: monitor,
                projection: resolved.projectionOptions()
            )

            return IPCWorkspaceBarMonitor(
                id: IPCDisplayRef.identifier(monitor.id),
                name: monitor.name,
                enabled: resolved.enabled,
                isVisible: isVisible,
                showLabels: resolved.showLabels,
                backgroundOpacity: resolved.backgroundOpacity,
                barHeight: Double(geometry.barHeight),
                scratchpads: projection.scratchpads.map(workspaceBarScratchpad(from:)),
                workspaces: projection.items.map(workspaceBarWorkspace(from:))
            )
        }

        return IPCWorkspaceBarQueryResult(
            interactionMonitorId: controller.workspaceManager.interactionMonitorId.map(IPCDisplayRef.identifier),
            monitors: monitors
        )
    }

    func activeWorkspaceResult() -> IPCActiveWorkspaceQueryResult {
        let (monitor, workspace) = controller.interactionWorkspaceProjection()
        let focusedApp: IPCAppRef?

        if let workspace,
           let focusedToken = controller.workspaceManager.nativeManagedFocusToken,
           let entry = controller.workspaceManager.entry(for: focusedToken),
           entry.workspaceId == workspace.id
        {
            if let hosted = entry.target.hostedMetadata {
                focusedApp = IPCAppRef(name: hosted.title, bundleId: hosted.appId)
            } else {
                focusedApp = IPCAppRef(appInfo: controller.appInfoCache.info(for: entry.pid))
            }
        } else {
            focusedApp = nil
        }

        return IPCActiveWorkspaceQueryResult(
            display: monitor.map(IPCDisplayRef.init(monitor:)),
            workspace: workspace.map { IPCWorkspaceRef(descriptor: $0, settings: controller.settings) },
            focusedApp: focusedApp
        )
    }

    func focusedMonitorResult() -> IPCFocusedMonitorQueryResult {
        let (monitor, activeWorkspace) = controller.interactionWorkspaceProjection()

        return IPCFocusedMonitorQueryResult(
            display: monitor.map(IPCDisplayRef.init(monitor:)),
            activeWorkspace: activeWorkspace.map { IPCWorkspaceRef(descriptor: $0, settings: controller.settings) }
        )
    }

    func appsResult() -> IPCAppsQueryResult {
        IPCAppsQueryResult(
            apps: controller.runningAppsWithWindows().map { app in
                IPCManagedAppSummary(
                    bundleId: app.bundleId ?? "",
                    appName: app.appName,
                    windowSize: IPCSize(
                        width: app.windowSize.width,
                        height: app.windowSize.height
                    )
                )
            }
        )
    }

    func metricsResult() -> IPCMetricsQueryResult {
        IPCMetricsQueryResult(
            axWrites: AXWriteMetrics.shared.snapshot(),
            displayTicks: controller.layoutRefreshController.displayTickMetricsSnapshot(),
            layoutBuilds: controller.layoutRefreshController.layoutBuildMetricsCounts(),
            process: ProcessResourceSnapshot.capture(),
            traceCaptureActive: FrameEffectTraceContext.isActive
        )
    }

    func focusedWindowResult(trace: FocusPipelineTrace.Projection? = nil) -> IPCFocusedWindowQueryResult {
        let started = trace == nil ? 0 : DispatchTime.now().uptimeNanoseconds
        guard let focusedToken = controller.workspaceManager.nativeManagedFocusToken,
              let entry = controller.workspaceManager.entry(for: focusedToken)
        else {
            return IPCFocusedWindowQueryResult(window: nil)
        }

        let workspaceDescriptor = controller.workspaceManager.descriptor(for: entry.workspaceId)
        let monitor = controller.workspaceManager.monitor(for: entry.workspaceId)
        let appInfo = controller.appInfoCache.info(for: entry.pid)
        let frame: CGRect?
        if let axRef = entry.axRef {
            frame = AXWindowService.framePreferFast(axRef)
        } else {
            frame = controller.shellAppWindowManager.frame(for: entry.token)
        }
        let hosted = entry.target.hostedMetadata
        let snapshot = IPCFocusedWindowSnapshot(
            id: IPCWindowOpaqueID.encode(token: focusedToken, sessionToken: sessionToken),
            pid: entry.pid,
            workspace: workspaceDescriptor.map { IPCWorkspaceRef(descriptor: $0, settings: controller.settings) },
            display: monitor.map(IPCDisplayRef.init(monitor:)),
            app: hosted.map { IPCAppRef(name: $0.title, bundleId: $0.appId) } ?? IPCAppRef(appInfo: appInfo),
            title: hosted?.title ?? AXWindowService.titlePreferFast(windowId: UInt32(entry.windowId)),
            frame: frame.map(IPCRect.init),
            isFullscreen: controller.workspaceManager.layoutTopology(for: entry.workspaceId).isFullscreen(focusedToken)
        )

        let result = IPCFocusedWindowQueryResult(window: snapshot)
        if let trace {
            FocusPipelineTrace.record(.projection(
                trace, token: focusedToken, startNs: started, endNs: DispatchTime.now().uptimeNanoseconds
            ))
        }
        return result
    }

    func windowsResult(_ request: IPCQueryRequest) -> IPCWindowsQueryResult {
        IPCWindowQueryProjection(
            controller: controller,
            sessionToken: sessionToken,
            request: request,
            windowOrderedInProvider: windowOrderedInProvider,
            windowBoundsProvider: windowBoundsProvider
        ).result()
    }

    func workspacesResult(_ request: IPCQueryRequest) -> IPCWorkspacesQueryResult {
        IPCWorkspaceQueryProjection(
            controller: controller,
            sessionToken: sessionToken,
            request: request
        ).result()
    }

    func displaysResult(_ request: IPCQueryRequest) -> IPCDisplaysQueryResult {
        let fieldSet = IPCQuerySelection.requestedFieldSet(from: request)
        let currentMonitorId = controller.workspaceManager.interactionMonitorId ?? controller.monitorForInteraction()?
            .id
        var displays = Monitor.sortedByPosition(controller.workspaceManager.monitors)
            .filter { monitor in
                matchesDisplayQuery(monitor, selectors: request.selectors, currentMonitorId: currentMonitorId)
            }
            .map { monitor in
                displaySnapshot(from: monitor, currentMonitorId: currentMonitorId, fields: fieldSet)
            }
        if request.selectors.managed != true {
            let lifecycle = controller.serviceLifecycleManager
            let claimed = lifecycle.externalClaims?.claimedMonitors ?? []
            let withheld = [(claimed, true), (lifecycle.withheldDisplays.unmanaged, false)]
            for (monitors, isClaimed) in withheld {
                for monitor in Monitor.sortedByPosition(monitors)
                    where matchesDisplayQuery(monitor, selectors: request.selectors, currentMonitorId: currentMonitorId)
                {
                    displays.append(displaySnapshot(
                        from: monitor, currentMonitorId: nil, fields: fieldSet, externallyClaimed: isClaimed
                    ))
                }
            }
        }

        return IPCDisplaysQueryResult(displays: displays)
    }

    func rulesResult() -> IPCRulesQueryResult {
        IPCRuleProjection.result(
            settings: controller.settings,
            windowRuleEngine: controller.windowRuleEngine
        )
    }

    func ruleActionsResult() -> IPCRuleActionsQueryResult {
        IPCRuleActionsQueryResult(ruleActions: IPCAutomationManifest.ruleActionDescriptors)
    }

    func queriesResult() -> IPCQueriesQueryResult {
        IPCQueriesQueryResult(queries: IPCAutomationManifest.queryDescriptors)
    }

    func commandsResult() -> IPCCommandsQueryResult {
        IPCCommandsQueryResult(
            commands: IPCAutomationManifest.commandDescriptors,
            workspaceActions: IPCAutomationManifest.workspaceActionDescriptors,
            windowActions: IPCAutomationManifest.windowActionDescriptors,
            windowMarkActions: IPCAutomationManifest.windowMarkActionDescriptors,
            windowGatherActions: IPCAutomationManifest.windowGatherActionDescriptors,
            dwindleActions: IPCAutomationManifest.dwindleActionDescriptors,
            shellActions: IPCAutomationManifest.shellActionDescriptors
        )
    }

    func subscriptionsResult() -> IPCSubscriptionsQueryResult {
        IPCSubscriptionsQueryResult(subscriptions: IPCAutomationManifest.subscriptionDescriptors)
    }

    func capabilitiesResult() -> IPCCapabilitiesQueryResult {
        IPCCapabilitiesQueryResult(
            protocolVersion: OmniWMIPCProtocol.version,
            appVersion: appVersion,
            authorizationRequired: true,
            windowIdScope: "session",
            queries: IPCAutomationManifest.queryDescriptors,
            commands: IPCAutomationManifest.commandDescriptors,
            captureActions: IPCAutomationManifest.captureActionDescriptors,
            ruleActions: IPCAutomationManifest.ruleActionDescriptors,
            workspaceActions: IPCAutomationManifest.workspaceActionDescriptors,
            windowActions: IPCAutomationManifest.windowActionDescriptors,
            windowMarkActions: IPCAutomationManifest.windowMarkActionDescriptors,
            windowGatherActions: IPCAutomationManifest.windowGatherActionDescriptors,
            dwindleActions: IPCAutomationManifest.dwindleActionDescriptors,
            shellActions: IPCAutomationManifest.shellActionDescriptors,
            subscriptions: IPCAutomationManifest.subscriptionDescriptors
        )
    }
}

extension IPCQueryRouter {
    func externalClaimsResult() -> IPCExternalClaimsQueryResult {
        let claims = controller.serviceLifecycleManager.externalClaims
        let report = claims?.inspection() ?? ClaimInspection()
        return IPCExternalClaimsQueryResult(
            protocolVersion: ClaimWire.version,
            enabled: controller.settings.externalClaimsEnabled,
            active: claims?.session != nil,
            status: controller.externalClaimsStatus,
            session: claims?.session?.id.uuidString,
            revision: claims?.snapshot?.revision ?? 0,
            claimedDisplays: claims?.claimedDisplayCount ?? 0,
            heldWindows: claims?.heldWindowCount ?? 0,
            boundWindowClaimCount: report.boundWindows,
            producers: claims?.snapshot?.producers.map(IPCExternalClaimsProducer.init) ?? [],
            requestedDisplays: report.requestedDisplays.map(IPCExternalClaimsDisplay.init),
            effectiveDisplays: report.effectiveDisplays.map(IPCExternalClaimsDisplay.init),
            refusedMainDisplays: report.refusedMainDisplays.map(IPCExternalClaimsDisplay.init),
            reservations: report.reservations.map(IPCExternalClaimsReservation.init),
            notYetBoundWindows: report.unboundWindows.map(IPCExternalClaimsWindow.init)
        )
    }

    func inactiveDimmingResult() -> IPCInactiveDimmingQueryResult {
        let dimming = controller.settings.borders.inactiveWindowDimming
        return IPCInactiveDimmingQueryResult(
            enabled: dimming.enabled, direction: dimming.direction, strength: dimming.strength
        )
    }

    func dwindleTreeResult() -> IPCDwindleTreeQueryResult {
        guard let workspace = controller.interactionWorkspaceProjection().workspace else {
            return IPCDwindleTreeQueryResult(workspace: nil, tree: nil, tooLarge: false)
        }
        let reference = IPCWorkspaceRef(descriptor: workspace, settings: controller.settings)
        let manager = controller.workspaceManager
        let engine: DwindleLayoutEngine
        switch manager.dwindleTreeAccess(for: workspace.id) {
        case .unavailable:
            return IPCDwindleTreeQueryResult(workspace: reference, tree: nil, tooLarge: false)
        case .tooLarge:
            return IPCDwindleTreeQueryResult(workspace: reference, tree: nil, tooLarge: true)
        case let .ready(ready):
            engine = ready
        }
        let windows = manager.windowQueries
        var nodes: [IPCDwindleNode] = []
        var hasher = Hasher()
        hasher.combine(sessionToken)
        let read = engine.readTree(
            in: workspace.id, hasher: hasher,
            admission: { windows.tiledAdmission(of: $0, in: workspace.id) },
            split: { orientation, ratio in
                let axis: IPCResizeAxis = orientation == .vertical ? .vertical : .horizontal
                nodes.append(IPCDwindleNode(orientation: axis, ratio: ratio))
                return true
            },
            leaf: { tile, active in
                let ids = tile.map { IPCWindowOpaqueID.encode(token: $0.token, sessionToken: sessionToken) }
                nodes.append(IPCDwindleNode(members: ids, active: active + 1))
                return true
            }
        )
        guard case let .read(preselection, revision) = read else {
            return IPCDwindleTreeQueryResult(workspace: reference, tree: nil, tooLarge: false)
        }
        let tree = IPCDwindleTree(
            workspaceId: workspace.id.uuidString,
            revision: String(format: "%016llX", revision),
            preselect: preselection.map(IPCDirection.init(direction:)),
            nodes: nodes
        )
        return IPCDwindleTreeQueryResult(workspace: reference, tree: tree, tooLarge: false)
    }
}

extension IPCQueryRouter {
    private func workspaceBarWorkspace(from item: WorkspaceBarItem) -> IPCWorkspaceBarWorkspace {
        IPCWorkspaceBarWorkspace(
            id: item.id.uuidString,
            rawName: item.rawName,
            displayName: item.name,
            number: workspaceNumber(from: item.rawName),
            isFocused: item.isFocused,
            windows: item.windows.map(workspaceBarApp(from:))
        )
    }

    private func workspaceBarApp(from item: WorkspaceBarWindowItem) -> IPCWorkspaceBarApp {
        IPCWorkspaceBarApp(
            id: IPCWindowOpaqueID.encode(token: item.id, sessionToken: sessionToken),
            appName: item.appName,
            bundleId: item.bundleId,
            isFocused: item.isFocused,
            windowCount: item.windowCount,
            allWindows: item.allWindows.map { window in
                IPCWorkspaceBarWindow(
                    id: IPCWindowOpaqueID.encode(token: window.id, sessionToken: sessionToken),
                    title: window.title,
                    isFocused: window.isFocused
                )
            }
        )
    }

    private func workspaceBarScratchpad(from item: WorkspaceBarScratchpadItem) -> IPCWorkspaceBarScratchpad {
        IPCWorkspaceBarScratchpad(
            index: item.index,
            label: item.label,
            windows: item.windows.map(workspaceBarApp(from:)),
            isVisible: item.isVisible
        )
    }

    private func displaySnapshot(
        from monitor: Monitor,
        currentMonitorId: Monitor.ID?,
        fields: Set<String>?,
        externallyClaimed: Bool = false
    ) -> IPCDisplayQuerySnapshot {
        let activeWorkspace = externallyClaimed ? nil : controller.workspaceManager.activeWorkspace(on: monitor.id)
        let gaps = controller.settings.gaps.resolved(for: monitor)
        return IPCDisplayQuerySnapshot(
            id: IPCQuerySelection.include("id", in: fields) ? IPCDisplayRef.identifier(monitor.id) : nil,
            name: IPCQuerySelection.include("name", in: fields) ? monitor.name : nil,
            isMain: IPCQuerySelection.include("is-main", in: fields) ? monitor.isMain : nil,
            isCurrent: IPCQuerySelection.include("is-current", in: fields) ? (currentMonitorId == monitor.id) : nil,
            frame: IPCQuerySelection.include("frame", in: fields) ? IPCRect(monitor.frame) : nil,
            visibleFrame: IPCQuerySelection.include("visible-frame", in: fields) ? IPCRect(monitor.visibleFrame) : nil,
            hasNotch: IPCQuerySelection.include("has-notch", in: fields) ? monitor.hasNotch : nil,
            orientation: IPCQuerySelection.include("orientation", in: fields)
                ? ipcDisplayOrientation(from: controller.settings.monitors.effectiveOrientation(for: monitor)) : nil,
            innerGap: IPCQuerySelection.include("inner-gap", in: fields) ? Double(gaps.innerGap) : nil,
            outerGapLeft: IPCQuerySelection.include("outer-gap-left", in: fields) ? Double(gaps.outerGapLeft) : nil,
            outerGapRight: IPCQuerySelection.include("outer-gap-right", in: fields) ? Double(gaps.outerGapRight) : nil,
            outerGapTop: IPCQuerySelection.include("outer-gap-top", in: fields) ? Double(gaps.outerGapTop) : nil,
            outerGapBottom: IPCQuerySelection
                .include("outer-gap-bottom", in: fields) ? Double(gaps.outerGapBottom) : nil,
            fullscreenUsesOuterGaps: IPCQuerySelection.include("fullscreen-uses-outer-gaps", in: fields)
                ? gaps.fullscreenUsesOuterGaps : nil,
            activeWorkspace: IPCQuerySelection.include("active-workspace", in: fields) ? activeWorkspace
                .map { IPCWorkspaceRef(
                    descriptor: $0,
                    settings: controller.settings
                ) } : nil,
            uuid: IPCQuerySelection.include("uuid", in: fields) ? monitor.displayUUID : nil,
            notch: IPCQuerySelection.include("notch", in: fields)
                ? monitor.notchRange.map { IPCSpan(start: Double($0.lowerBound), end: Double($0.upperBound)) } : nil,
            menuBarHeight: IPCQuerySelection.include("menu-bar-height", in: fields)
                ? Double(max(0, monitor.frame.maxY - monitor.visibleFrame.maxY)) : nil,
            barFrames: IPCQuerySelection.include("bar-frames", in: fields)
                ? controller.workspaceBarManager.visibleBarFrames(on: monitor.id).map(IPCRect.init) : nil,
            reservedInsets: IPCQuerySelection.include("reserved-insets", in: fields)
                ? controller.workspaceBarReservedInsets(for: monitor).ipcInsets : nil,
            externallyClaimed: IPCQuerySelection.include("externally-claimed", in: fields) ? externallyClaimed : nil
        )
    }

    private func matchesDisplayQuery(
        _ monitor: Monitor,
        selectors: IPCQuerySelectors,
        currentMonitorId: Monitor.ID?
    ) -> Bool {
        if let displaySelector = selectors.display,
           !IPCQuerySelection.matchesDisplaySelector(monitor: monitor, candidate: displaySelector)
        {
            return false
        }

        if selectors.main == true, !monitor.isMain {
            return false
        }

        if selectors.current == true, monitor.id != currentMonitorId {
            return false
        }

        return true
    }

    private func workspaceNumber(from rawName: String) -> Int? {
        WorkspaceIDPolicy.workspaceNumber(from: rawName)
    }

    private func appRef(name: String?, bundleId: String?) -> IPCAppRef? {
        guard let name else { return nil }
        return IPCAppRef(name: name, bundleId: bundleId)
    }

    private func ipcDisplayOrientation(from orientation: Monitor.Orientation) -> IPCDisplayOrientation {
        switch orientation {
        case .horizontal:
            .horizontal
        case .vertical:
            .vertical
        }
    }
}
