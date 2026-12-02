// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

struct ConfigPlacementPolicy: Sendable {
    enum NiriPlacement: Equatable, Sendable {
        case `default`
        case ownColumn(tabbed: Bool)
        case focusedTab

        init(_ placement: omni_config_niri_placement) {
            switch placement.kind {
            case OMNI_CONFIG_NIRI_PLACEMENT_DEFAULT: self = .default
            case OMNI_CONFIG_NIRI_PLACEMENT_OWN_COLUMN: self = .ownColumn(tabbed: placement.tabbed)
            case OMNI_CONFIG_NIRI_PLACEMENT_FOCUSED_TAB: self = .focusedTab
            default: preconditionFailure("Unknown initial Niri placement")
            }
        }
    }

    struct NiriPolicy: Equatable, Sendable {
        let otherwise: NiriPlacement
        let atColumnCount: Int32
        let atCountAction: NiriPlacement

        var canUseFocusedTab: Bool {
            otherwise == .focusedTab || atCountAction == .focusedTab
        }

        func action(columnCount: Int) -> NiriPlacement {
            atColumnCount > 0 && columnCount >= Int(atColumnCount) ? atCountAction : otherwise
        }
    }

    fileprivate let bundleMatch: [UInt8]
    fileprivate let workspaceMatch: String?
    fileprivate let displayMatch: [UInt8]
    let workspace: String?
    let niri: NiriPolicy?

    init(_ policy: omni_config_placement_policy) {
        bundleMatch = Self.nameBytes(policy.match_bundle_id)
        workspaceMatch = Self.name(policy.match_workspace)
        displayMatch = Self.nameBytes(policy.match_display)
        workspace = Self.name(policy.workspace)
        niri = policy.has_niri ? NiriPolicy(
            otherwise: NiriPlacement(policy.otherwise),
            atColumnCount: policy.at_column_count,
            atCountAction: NiriPlacement(policy.at_count_action)
        ) : nil
    }

    private static func nameBytes(_ span: omni_config_span) -> [UInt8] {
        Array(UnsafeRawBufferPointer(start: span.data, count: span.length))
    }

    private static func name(_ span: omni_config_span) -> String? {
        span.data.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: span.length), as: UTF8.self) }
    }

    borrowing func matchesBundle(_ bundleId: borrowing String?) -> Bool {
        Self.matches(bundleId, bytes: bundleMatch)
    }

    fileprivate static func matchesWorkspace(
        _ name: borrowing String?, rawName: borrowing String?, configurations: Span<WorkspaceConfiguration>
    ) -> Bool {
        if name == nil { return true }
        guard rawName != nil else { return false }
        return matchesWorkspaceName(name!, rawName: rawName!, configurations: configurations)
    }

    private static func matchesWorkspaceName(
        _ name: borrowing String, rawName: borrowing String, configurations: Span<WorkspaceConfiguration>
    ) -> Bool {
        if rawName.utf8.elementsEqual(name.utf8) { return true }
        for index in configurations.indices {
            guard configurations[index].name.utf8.elementsEqual(rawName.utf8),
                  configurations[index].displayName != nil
            else { continue }
            if configurations[index].displayName!.utf8.elementsEqual(name.utf8) { return true }
        }
        return false
    }

    fileprivate borrowing func matchesMonitor(_ monitors: Span<Monitor>, at index: Int?) -> Bool {
        if displayMatch.isEmpty { return true }
        guard let index else { return false }
        return Self.matchesBytes(monitors[index].name, bytes: displayMatch)
    }

    private static func matches(_ name: borrowing String?, bytes: borrowing [UInt8]) -> Bool {
        if bytes.isEmpty { return true }
        guard name != nil else { return false }
        return matchesBytes(name!, bytes: bytes)
    }

    private static func matchesBytes(_ name: borrowing String, bytes: borrowing [UInt8]) -> Bool {
        name.utf8.elementsEqual(bytes)
    }
}

struct ConfigPlacementPolicies: ~Copyable {
    struct Decision {
        let workspace: String?
        let niri: ConfigPlacementPolicy.NiriPolicy?
    }

    private let values: [ConfigPlacementPolicy]
    let needsWorkspaceName: Bool
    let needsDisplayName: Bool
    let canUseFocusedTab: Bool

    init(_ values: [ConfigPlacementPolicy] = []) {
        self.values = values
        needsWorkspaceName = values.contains { $0.workspaceMatch != nil }
        needsDisplayName = values.contains { !$0.displayMatch.isEmpty }
        canUseFocusedTab = values.contains { $0.niri?.canUseFocusedTab == true }
    }

    var isEmpty: Bool {
        values.isEmpty
    }

    @inline(never)
    borrowing func firstBundleIndex(bundleId: borrowing String?) -> Int? {
        let policies = values.span
        for index in policies.indices where policies[index].matchesBundle(bundleId) { return index }
        return nil
    }

    @inline(never)
    borrowing func firstDestinationIndex(
        bundleId: borrowing String?, workspaceName: borrowing String?, monitorId: Monitor.ID?,
        monitors: Span<Monitor>, configurations: Span<WorkspaceConfiguration>
    ) -> Int? {
        var monitorIndex: Int?
        if let monitorId {
            for index in monitors.indices where monitors[index].id == monitorId {
                monitorIndex = index
                break
            }
        }
        let policies = values.span
        for index in policies.indices {
            guard policies[index].matchesBundle(bundleId),
                  policies[index].matchesMonitor(monitors, at: monitorIndex),
                  ConfigPlacementPolicy.matchesWorkspace(
                      policies[index].workspaceMatch, rawName: workspaceName, configurations: configurations
                  )
            else { continue }
            return index
        }
        return nil
    }

    borrowing func decision(at index: Int) -> Decision {
        let policies = values.span
        return Decision(workspace: policies[index].workspace, niri: policies[index].niri)
    }
}

extension ConfigScriptStage {
    static var placementCallback: omni_config_placement_callback {
        { context, policy in
            guard let context, let policy else { return false }
            let stage = context.assumingMemoryBound(to: ConfigScriptStage.self)
            stage.pointee.placements.append(ConfigPlacementPolicy(policy.pointee))
            return true
        }
    }
}
