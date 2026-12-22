// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum RelayoutSchedulingPolicy: Equatable, Sendable {
    case plain
    case debounced(nanoseconds: UInt64, dropWhileBusy: Bool)

    var debounceInterval: UInt64 {
        switch self {
        case .plain:
            0
        case let .debounced(nanoseconds, _):
            nanoseconds
        }
    }

    var shouldDropWhileBusy: Bool {
        switch self {
        case .plain:
            false
        case let .debounced(_, dropWhileBusy):
            dropWhileBusy
        }
    }
}

enum RefreshRequestRoute: Equatable, Sendable {
    case fullRescan
    case relayout
    case immediateRelayout
    case visibilityRefresh
    case windowRemoval
}

enum RescanScope: Equatable, Sendable {
    case all
    case targeted(
        appPIDs: Set<pid_t>,
        nativeSpaceIds: Set<UInt64>,
        nativeSpaceWindowIdsByPID: [pid_t: Set<Int>] = [:],
        createdWindowIds: Set<Int> = []
    )

    var appPIDs: Set<pid_t> {
        guard case let .targeted(appPIDs, _, _, _) = self else { return [] }
        return appPIDs
    }

    var nativeSpaceIds: Set<UInt64> {
        guard case let .targeted(_, nativeSpaceIds, _, _) = self else { return [] }
        return nativeSpaceIds
    }

    var nativeSpaceWindowIdsByPID: [pid_t: Set<Int>] {
        guard case let .targeted(_, _, windowIdsByPID, _) = self else { return [:] }
        return windowIdsByPID
    }

    var targetedPIDs: Set<pid_t> {
        appPIDs.union(nativeSpaceWindowIdsByPID.keys)
    }

    var nativeSpaceWindowIds: Set<Int> {
        Set(nativeSpaceWindowIdsByPID.values.joined())
    }

    var isEmpty: Bool {
        guard case let .targeted(appPIDs, nativeSpaceIds, windowIdsByPID, _) = self else { return false }
        return appPIDs.isEmpty && nativeSpaceIds.isEmpty && windowIdsByPID.isEmpty
    }

    func merged(with other: RescanScope) -> RescanScope {
        switch (self, other) {
        case (.all, _),
             (_, .all):
            .all
        case let (
            .targeted(existingPIDs, existingSpaceIds, existingWindowIdsByPID, existingCreatedIds),
            .targeted(incomingPIDs, incomingSpaceIds, incomingWindowIdsByPID, incomingCreatedIds)
        ):
            .targeted(
                appPIDs: existingPIDs.union(incomingPIDs),
                nativeSpaceIds: incomingSpaceIds.isEmpty ? existingSpaceIds : incomingSpaceIds,
                nativeSpaceWindowIdsByPID: incomingSpaceIds.isEmpty
                    ? existingWindowIdsByPID
                    : incomingWindowIdsByPID,
                createdWindowIds: existingCreatedIds.union(incomingCreatedIds)
            )
        }
    }
}

enum RefreshReason: String, Sendable {
    case startup
    case appLaunched
    case unlock
    case activeSpaceChanged
    case monitorConfigurationChanged
    case appRulesChanged
    case workspaceConfigChanged
    case layoutConfigChanged
    case monitorSettingsChanged
    case gapsChanged
    case workspaceTransition
    case appActivationTransition
    case workspaceLayoutToggled
    case appTerminated
    case windowRuleReevaluation
    case externalTransfer
    case observedConstraintsChanged
    case layoutCommand
    case interactiveGesture
    case axWindowCreated
    case axWindowChanged
    case staleLayoutPlan
    case staleFullRescan
    case windowDestroyed
    case appHidden
    case windowMinimized
    case windowDeminiaturized
    case windowWithdrawn
    case windowReopened
    case appUnhidden
    case overviewMutation

    var requestRoute: RefreshRequestRoute {
        switch self {
        case .startup,
             .appLaunched,
             .unlock,
             .activeSpaceChanged,
             .monitorConfigurationChanged,
             .appRulesChanged,
             .staleFullRescan:
            .fullRescan
        case .layoutConfigChanged,
             .monitorSettingsChanged,
             .gapsChanged,
             .workspaceConfigChanged,
             .workspaceLayoutToggled,
             .appTerminated,
             .windowRuleReevaluation,
             .externalTransfer,
             .observedConstraintsChanged,
             .axWindowCreated,
             .axWindowChanged,
             .staleLayoutPlan:
            .relayout
        case .workspaceTransition,
             .appActivationTransition,
             .layoutCommand,
             .interactiveGesture,
             .overviewMutation:
            .immediateRelayout
        case .windowMinimized,
             .windowDeminiaturized,
             .windowWithdrawn,
             .windowReopened,
             .appHidden,
             .appUnhidden:
            .visibilityRefresh
        case .windowDestroyed:
            .windowRemoval
        }
    }

    var relayoutSchedulingPolicy: RelayoutSchedulingPolicy {
        switch self {
        case .startup,
             .appLaunched,
             .unlock,
             .activeSpaceChanged,
             .monitorConfigurationChanged,
             .appRulesChanged,
             .workspaceConfigChanged,
             .layoutConfigChanged,
             .monitorSettingsChanged,
             .gapsChanged,
             .workspaceTransition,
             .appActivationTransition,
             .workspaceLayoutToggled,
             .appTerminated,
             .staleFullRescan,
             .windowRuleReevaluation,
             .externalTransfer,
             .observedConstraintsChanged,
             .layoutCommand,
             .interactiveGesture,
             .windowMinimized,
             .windowDeminiaturized,
             .windowWithdrawn,
             .windowReopened,
             .appHidden,
             .appUnhidden,
             .overviewMutation,
             .axWindowCreated:
            .plain
        case .axWindowChanged:
            .debounced(nanoseconds: 8_000_000, dropWhileBusy: true)
        case .staleLayoutPlan:
            .plain
        case .windowDestroyed:
            .plain
        }
    }

    var recoversFocusAfterVisibilityChange: Bool {
        self == .appHidden || self == .windowMinimized || self == .windowWithdrawn
    }
}
