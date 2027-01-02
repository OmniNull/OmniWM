// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMIPC

struct ShellBitmapSet {
    private(set) var live: Set<String> = []
    private var retired: Set<String> = []

    mutating func replace(with bitmaps: Set<String>) -> Set<String> {
        let stale = retired.subtracting(bitmaps)
        retired = live.subtracting(bitmaps)
        live = bitmaps
        return stale
    }

    mutating func publish(_ bitmaps: [String: CGImage], to set: (CGImage?, String) -> Void) {
        for (id, image) in bitmaps where !live.contains(id) {
            set(image, id)
        }
        for id in replace(with: Set(bitmaps.keys)) {
            set(nil, id)
        }
    }
}

@MainActor
struct ShellBarContents {
    private let monitor: Monitor
    private let projection: WorkspaceBarProjection
    private let labels: [String: String]
    let data: ShellBarData
    private(set) var icons: [String: NSImage] = [:]

    init(_ bar: DesiredBarSurface, sessionToken: String, badges: WorkspaceBarBadgeService) {
        monitor = bar.monitor
        projection = bar.snapshot.projection
        labels = badges.labels
        data = ShellBarData(
            monitor: bar.monitor,
            snapshot: bar.snapshot,
            style: ShellBarStyle(),
            sessionToken: sessionToken,
            badges: badges,
            icons: &icons
        )
    }

    func matches(_ bar: DesiredBarSurface, badges: WorkspaceBarBadgeService) -> Bool {
        monitor == bar.monitor && labels == badges.labels && data.badges == badges.mode.rawValue
            && projection == bar.snapshot.projection
    }
}

extension WorkspaceBarManager {
    func shellBarContents(of bar: DesiredBarSurface) -> ShellBarContents {
        if let built = shellBarContents[bar.monitor.id], built.matches(bar, badges: notificationBadges) { return built }
        let contents = ShellBarContents(bar, sessionToken: shellSessionToken, badges: notificationBadges)
        shellBarContents[bar.monitor.id] = contents
        return contents
    }
}

struct ShellDragState: Equatable {
    var sources: Set<WindowToken> = []
    var highlights: [WorkspaceBarDropHighlight] = []
}

extension ShellBarDrag {
    init?(_ state: ShellDragState, snapshot: WorkspaceBarSnapshot, sessionToken: String) {
        guard !state.sources.isEmpty || !state.highlights.isEmpty else { return nil }
        let names = Dictionary(snapshot.items.map { ($0.id, $0.rawName) }) { first, _ in first }
        let id = { (token: WindowToken) in
            IPCWindowOpaqueID.encode(pid: token.pid, windowId: token.windowId, sessionToken: sessionToken)
        }
        self.init(sources: state.sources.map(id).sorted())
        for highlight in state.highlights {
            switch highlight {
            case let .workspace(workspace):
                workspaces += names[workspace].map { [$0] } ?? []
            case let .gap(workspace, before):
                gaps += names[workspace].map { [Gap(workspace: $0, before: before + 1)] } ?? []
            case let .icon(_, token):
                icons.append(id(token))
            }
        }
    }
}

extension ShellBarStyle {
    @MainActor
    init(
        _ resolved: ResolvedBarSettings, settings: WorkspaceBarSettings, snapshot: WorkspaceBarSnapshot,
        menuBarHidden: Bool
    ) {
        let hex = { (color: SettingsColor?) -> String? in
            color.map { color in
                String(
                    format: "#%02X%02X%02X%02X",
                    Int((color.red * 255).rounded()),
                    Int((color.green * 255).rounded()),
                    Int((color.blue * 255).rounded()),
                    Int((color.alpha * 255).rounded())
                )
            }
        }
        self.init(
            height: Double(snapshot.barHeight),
            labels: resolved.showLabels,
            backgrounds: resolved.showItemBackgrounds,
            accents: resolved.showAccentHighlights,
            inactive: resolved.inactiveIconOpacity ?? -1,
            position: resolved.position.rawValue,
            vertical: resolved.position.isVertical,
            fullWidth: resolved.fullWidth,
            notch: resolved.notchMode.rawValue,
            notchWidth: resolved.notchActiveZoneWidth,
            level: resolved.windowLevel.rawValue,
            offsetX: resolved.xOffset,
            offsetY: resolved.yOffset,
            autoHide: resolved.autoHide,
            reveal: settings.resolvedRevealModifier.rawValue,
            opacity: resolved.backgroundOpacity,
            transparent: resolved.transparentBackground,
            solidBlack: resolved.solidBlackBackground,
            accentColor: hex(resolved.accentColor),
            textColor: hex(resolved.textColor),
            statsButton: resolved.systemStatsButton,
            secureInput: snapshot.secureInputActive,
            keyboardMode: snapshot.keyboardMode.rawValue,
            previews: settings.resolvedHoverPreviewsEnabled,
            hideInFullscreen: settings.resolvedHideInNativeFullscreen,
            hidesMenuBar: WorkspaceBarManager.coversAppMenus(resolved, menuBarHidden: menuBarHidden)
        )
    }
}

extension ShellBarData {
    @MainActor
    init(
        monitor: Monitor,
        snapshot: WorkspaceBarSnapshot,
        style: ShellBarStyle,
        sessionToken: String,
        badges: WorkspaceBarBadgeService,
        icons: inout [String: NSImage]
    ) {
        let projection = snapshot.projection
        layoutWindowTargets = projection.layoutWindowTargets
        self.monitor = monitor.name
        self.monitorId = IPCDisplayRef.identifier(monitor.id)
        scale = monitor.backingScale
        self.badges = badges.mode.rawValue
        self.style = style
        var resolved: [String: NSImage] = [:]
        let items = { (windows: [WorkspaceBarWindowItem], floating: Bool) in
            windows.map { window in
                var item = Self.item(window, sessionToken: sessionToken, badges: badges)
                item.floating = floating
                resolved[item.id] = window.icon
                return item
            }
        }
        workspaces = projection.items.map { item in
            ShellBarWorkspace(
                id: item.rawName,
                name: item.name,
                focused: item.isFocused,
                windows: items(item.tiledWindows, false) + items(item.floatingWindows, true)
            )
        }
        scratchpads = projection.scratchpads.map { scratchpad in
            ShellBarScratchpad(
                id: scratchpad.index,
                name: scratchpad.name,
                focused: scratchpad.isFocused,
                revealed: scratchpad.isRevealed,
                visible: scratchpad.isVisible,
                windows: items(scratchpad.windows, false)
            )
        }
        icons.merge(resolved) { current, _ in current }
    }

    @MainActor
    private static func item(
        _ window: WorkspaceBarWindowItem,
        sessionToken: String,
        badges: WorkspaceBarBadgeService
    ) -> ShellBarItem {
        var minimized = 0
        let windows = window.allWindows.map { info in
            if info.isMinimized { minimized += 1 }
            return ShellBarWindow(
                id: id(info.id, sessionToken),
                title: info.title,
                focused: info.isFocused,
                hidden: info.isAppHidden,
                minimized: info.isMinimized
            )
        }
        return ShellBarItem(
            id: window.allWindows.first?.id == window.id ? windows[0].id : id(window.id, sessionToken),
            bundle: window.bundleId ?? "",
            name: window.appName,
            focused: window.isFocused,
            count: window.windowCount,
            hidden: window.hiddenWindowCount,
            minimized: minimized,
            badge: badges.label(for: window.bundleId) ?? "",
            windows: windows,
            column: window.column
        )
    }

    private static func id(_ token: WindowToken, _ sessionToken: String) -> String {
        IPCWindowOpaqueID.encode(pid: token.pid, windowId: token.windowId, sessionToken: sessionToken)
    }
}
