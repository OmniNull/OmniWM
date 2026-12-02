// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

struct ConfigScriptEventFilterFields: OptionSet, Sendable {
    let rawValue: UInt8

    static let bundleId = Self(rawValue: 1 << 0)
    static let workspace = Self(rawValue: 1 << 1)
    static let monitor = Self(rawValue: 1 << 2)
}

extension ConfigScriptEventKind {
    var filterFields: ConfigScriptEventFilterFields {
        switch self {
        case .appActivated,
             .appDeactivated,
             .appHidden,
             .appShown,
             .appLaunched,
             .appQuit,
             .windowActive,
             .windowTitle,
             .windowMinimize,
             .windowFullscreen,
             .windowUpdateState,
             .windowMoved,
             .windowResized: .bundleId
        case .windowOpen,
             .windowClose,
             .windowMoveToWorkspace: [.bundleId, .workspace]
        case .workspaceActive,
             .workspaceCreated,
             .workspaceRemoved: .workspace
        case .workspaceMoveToMonitor: [.workspace, .monitor]
        case .monitorFocused,
             .monitorAdded,
             .monitorRemoved,
             .monitorLayoutChanged: .monitor
        case .keybindsSubmap,
             .configReloaded,
             .layoutChanged,
             .systemSleep,
             .systemWake,
             .systemTheme: []
        }
    }
}

extension ConfigScriptEventFilter {
    static func decode(
        _ pointer: UnsafePointer<omni_config_event_filter>?, for kind: ConfigScriptEventKind
    ) throws(ConfigScriptError) -> Self? {
        guard let fields = pointer?.pointee else { return nil }
        let allowed = kind.filterFields
        return try Self(
            bundleIDs: bytes(fields.bundle_id, "bundleId", allowed: allowed.contains(.bundleId), kind: kind),
            workspaces: bytes(fields.workspace, "workspace", allowed: allowed.contains(.workspace), kind: kind),
            monitors: bytes(fields.monitor, "monitor", allowed: allowed.contains(.monitor), kind: kind)
        )
    }

    private static func bytes(
        _ values: omni_config_filter_values, _ key: String, allowed: Bool, kind: ConfigScriptEventKind
    ) throws(ConfigScriptError) -> [[UInt8]] {
        let words = UnsafeBufferPointer(start: values.words, count: values.count)
        if !allowed, !words.isEmpty {
            throw ConfigScriptError(
                line: nil,
                message: "Event '\(kind.rawValue)' does not support the '\(key)' filter."
            )
        }
        return words.map { span in
            Array(UnsafeRawBufferPointer(start: span.data, count: span.length))
        }
    }
}
