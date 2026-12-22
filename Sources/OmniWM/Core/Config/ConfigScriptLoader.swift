// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Dispatch
import Foundation
import OmniWMScriptHost

struct ConfigScriptBinding: Equatable, Sendable {
    let rawChord: String
    var chord: KeyBinding
    let command: HotkeyCommand
    let commandText: String
    let line: Int
    var source = "init.luau"
    var modeKey: KeyBinding?
    var mode: Int?
    var modeName: String?
    var reads: ConfigScriptReads = []
    var repeatWhileHeld = false
    var onRelease = false
    var label: String?
}

struct ConfigScriptNamedMode: Equatable, Sendable {
    let id: Int
    let name: String
    let oneShot: Bool
    let source: String
    let line: Int
}

struct ConfigScriptRule: Equatable, Sendable {
    let rule: AppRule
    let source: String
    let line: Int
}

struct ConfigScriptNamedCommand: Equatable, Sendable {
    let name: String
    let function: Int
    let source: String
    let line: Int
    var reads: ConfigScriptReads = []
    var fromWidgets = false
}

enum ConfigScriptEventKind: String, CaseIterable, Sendable {
    case workspaceActive = "workspace.active"
    case windowActive = "window.active"
    case monitorFocused = "monitor.focused"
    case keybindsSubmap = "keybinds.submap"
    case configReloaded = "config.reloaded"
    case layoutChanged = "layout.changed"
    case windowOpen = "window.open"
    case windowClose = "window.close"
    case windowMoveToWorkspace = "window.move_to_workspace"
    case workspaceCreated = "workspace.created"
    case workspaceRemoved = "workspace.removed"
    case workspaceMoveToMonitor = "workspace.move_to_monitor"
    case monitorAdded = "monitor.added"
    case monitorRemoved = "monitor.removed"
    case monitorLayoutChanged = "monitor.layout_changed"
    case windowTitle = "window.title"
    case windowMinimize = "window.minimize"
    case windowFullscreen = "window.fullscreen"
    case windowUpdateState = "window.update_state"
    case appActivated = "app.activated"
    case appDeactivated = "app.deactivated"
    case appHidden = "app.hidden"
    case appShown = "app.shown"
    case appLaunched = "app.launched"
    case appQuit = "app.quit"
    case systemSleep = "system.sleep"
    case systemWake = "system.wake"
    case systemTheme = "system.theme"
    case windowMoved = "window.moved"
    case windowResized = "window.resized"

    enum Delivery {
        case latest, edge, latestPerWindow
    }

    var delivery: Delivery {
        switch self {
        case .workspaceActive,
             .windowActive,
             .monitorFocused,
             .keybindsSubmap,
             .configReloaded,
             .layoutChanged,
             .appActivated,
             .appDeactivated,
             .systemTheme: .latest
        case .windowTitle,
             .windowMinimize,
             .windowFullscreen,
             .windowUpdateState,
             .windowMoved,
             .windowResized: .latestPerWindow
        default: .edge
        }
    }
}

struct ConfigScriptEventListener: Equatable, Sendable {
    let kind: ConfigScriptEventKind
    let function: Int
    let source: String
    let line: Int
    var reads: ConfigScriptReads = []
    var filter: ConfigScriptEventFilter?
}

struct ConfigScriptEventPayload: Equatable, Sendable {
    enum Edge: Equatable, Sendable {
        case title(String)
        case missed
        case appearance(dark: Bool)
        case minimized(Bool)
        case fullscreen(Bool)
        case floating(Bool)
        case workspace(id: String?, name: String?, previousId: String? = nil, previousName: String? = nil)
        case monitor(id: String?, name: String?, previousId: String? = nil, previousName: String? = nil)
        case geometry(
            frame: CGRect?,
            previousFrame: CGRect? = nil,
            visibleFrame: CGRect? = nil,
            previousVisibleFrame: CGRect? = nil
        )
    }

    let id: String?
    let name: String?
    let bundleId: String?
    let edge: Edge?

    init(id: String? = nil, name: String? = nil, bundleId: String? = nil, edge: Edge? = nil) {
        self.id = id
        self.name = name
        self.bundleId = bundleId
        self.edge = edge
    }
}

struct ConfigScriptEvaluation: Sendable {
    let bindings: [ConfigScriptBinding]
    let peakBytes: Int
    let rules: [ConfigScriptRule]
    let namedCommands: [ConfigScriptNamedCommand]
    var namedModes: [ConfigScriptNamedMode] = []
    var events: [ConfigScriptEventListener] = []
    var timers: [ConfigScriptTimer] = []
    var placements: [ConfigPlacementPolicy] = []
    var focusPolicies: [ConfigFocusPolicy] = []
    let moduleReads: Int
    let moduleExecutions: Int
    let generation: ConfigScriptGeneration?

    var readsMonitorFrames: Bool {
        bindings.contains { $0.reads.contains(.monitorFrames) }
            || namedCommands.contains { $0.reads.contains(.monitorFrames) }
            || events.contains { $0.reads.contains(.monitorFrames) }
            || timers.contains { $0.reads.contains(.monitorFrames) }
    }
}

struct ConfigScriptError: LocalizedError, Equatable {
    let line: Int?
    let message: String
    var source = "init.luau"

    var errorDescription: String? {
        message
    }
}

actor ConfigScriptLoader {
    static let sourceLimit = Int(OMNI_CONFIG_BYTE_LIMIT)
    static let heapLimit = 32 << 20
    static let recipeHeapLimit = 16 << 20
    static let cpuBudget: UInt64 = 100_000_000

    private let queue = DispatchSerialQueue(label: "com.barut.OmniWM.config.luau", qos: .userInitiated)
    nonisolated let store: ConfigScriptStore

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    init(store: ConfigScriptStore = ConfigScriptStore()) {
        self.store = store
    }

    nonisolated func makeGeneration() -> ConfigScriptGeneration {
        ConfigScriptGeneration(queue: queue, store: store)
    }

    nonisolated func evaluate(_ source: Data, hyperMask: UInt32) async throws -> ConfigScriptEvaluation {
        try await makeGeneration().evaluate(source, hyperMask: hyperMask)
    }

    nonisolated func load(fileURL: URL, hyperMask: UInt32) async -> ConfigScriptLoad {
        await load(root: ConfigScriptRoot(user: fileURL, store: store), hyperMask: hyperMask)
    }

    nonisolated func load(root: ConfigScriptRoot, hyperMask: UInt32) async -> ConfigScriptLoad {
        await ConfigScriptGeneration(queue: queue, store: root.store).load(root: root, hyperMask: hyperMask)
    }
}
