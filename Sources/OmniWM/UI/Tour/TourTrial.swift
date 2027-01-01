// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMIPC
import SwiftUI

@MainActor @Observable
final class TourTrial: NSObject {
    enum Step: Equatable {
        case needWindow, focusHere, noRoom, needColumns
        case join(Direction), tabs, separate(Direction)
        case grow, shrink
        case openPalette, bring(String)
        case showTerminal, hideTerminal
        case done

        func terminal(visible: Bool) -> Self {
            if visible { return .hideTerminal }
            return self == .hideTerminal ? .done : .showTerminal
        }
    }

    let part: TourPart
    let display: WelcomeDisplay
    private let orderFront: @MainActor (NSWindow) -> Void
    private let end: @MainActor (Bool) -> Void
    private(set) var step = Step.needWindow
    @ObservationIgnored private(set) var card: NoticePanel?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var member: WindowToken?
    @ObservationIgnored private var neighbor: WindowToken?
    @ObservationIgnored private var outward: Direction = .right

    private struct Size {
        let id: NodeId
        let span: CGFloat
        let vertical: Bool
    }

    @ObservationIgnored private var size: Size?
    @ObservationIgnored private var anchor: CommandPaletteSummonAnchor?
    @ObservationIgnored private var candidates: [WindowToken] = []

    private var controller: WMController {
        display.controller
    }

    var vertical: Bool {
        controller.settings.monitors.effectiveOrientation(for: display.monitor) == .vertical
    }

    static func isAvailable(for part: TourPart, on controller: WMController) -> Bool {
        guard controller.isEnabled else { return false }
        switch part {
        case .find:
            let palette = controller.settings.commandPalette
            return (palette.unifiedModes?.contains(.windows) ?? palette.isModeEnabled(.windows))
                && !controller.presentationShortcuts().chords(for: .paletteShortcut(.alternate)).isEmpty
        case .together: return true
        case .columns:
            guard let workspace = controller.activeWorkspace() else { return false }
            return controller.workspaceManager.activeLayoutKind(for: workspace.id) == .niri
        case .terminal:
            return controller.settings.quakeTerminal.enabled && controller.settings.quakeTerminal.provider == .ghostty
        case .workspaces,
             .switcher,
             .menu,
             .pins,
             .widgets,
             .community,
             .sponsors: return false
        }
    }

    init(
        part: TourPart, monitor: Monitor, controller: WMController,
        orderFront: @escaping @MainActor (NSWindow) -> Void,
        end: @escaping @MainActor (_ goesOn: Bool) -> Void
    ) {
        self.part = part
        display = WelcomeDisplay(monitor, of: controller)
        self.orderFront = orderFront
        self.end = end
    }

    private static let changes: [Notification.Name] = [
        .omniwmFocusChanged, .omniwmFocusedWorkspaceChanged, .omniwmFocusedMonitorChanged
    ]

    func begin() {
        guard !closed, card == nil else { return }
        guard display.isConnected, Self.isAvailable(for: part, on: controller) else {
            finish(false)
            return
        }
        area = display.monitor.visibleFrame
        let frame = cardFrame
        let panel = NoticePanel(contentRect: frame, registry: controller.ownedWindowRegistry, surfaceID: "tour-trial")
        panel.hasShadow = false
        let host = NSHostingView(rootView: TourTrialCard(trial: self))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.setFrame(frame, display: false)
        card = panel
        let refresh: @MainActor () -> Void = { [weak self] in self?.refresh() }
        controller.onTourCommand = refresh
        controller.surfaceReconciler.onSceneApplied = refresh
        let center = NotificationCenter.default
        if part == .terminal, let window = controller.quakeTerminalController.window {
            center.addObserver(
                self,
                selector: #selector(changed),
                name: NSWindow.didChangeOcclusionStateNotification,
                object: window
            )
        }
        for name in Self.changes {
            center.addObserver(self, selector: #selector(changed), name: name, object: controller)
        }
        center.addObserver(
            self,
            selector: #selector(changed),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        refresh()
        card.map(orderFront)
    }

    @ObservationIgnored private var area = CGRect.zero

    private var cardFrame: CGRect {
        let extent = TourTrialCard.size.fitting(in: area)
        return CGRect(
            x: area.midX - extent.width / 2,
            y: min(area.minY + 26, area.maxY - extent.height),
            width: extent.width,
            height: extent.height
        )
    }

    func close() {
        guard !closed else { return }
        closed = true
        guard let card else { return }
        controller.onTourCommand = nil
        controller.surfaceReconciler.onSceneApplied = nil
        let center = NotificationCenter.default
        for name in Self.changes {
            center.removeObserver(self, name: name, object: controller)
        }
        center.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        self.card = nil
        controller.ownedWindowRegistry.unregister(card)
        card.contentView = nil
        card.close()
        if paletteVisible {
            controller.commandPaletteController.dismiss(reason: .cancel)
        }
    }

    func finish(_ goesOn: Bool) {
        guard !closed, !goesOn || step == .done else { return }
        close()
        end(goesOn)
    }

    @objc private func changed(_: Notification) {
        refresh()
    }

    func refresh() {
        guard let card else { return }
        guard display.isConnected, controller.isEnabled, let workspace = display.workspaceId else {
            finish(false)
            return
        }
        let currentArea = display.monitor.visibleFrame
        if currentArea != area {
            area = currentArea
            card.setFrame(cardFrame, display: true)
        }
        guard step != .done else { return }
        let next = nextStep(in: workspace)
        if step != next { step = next }
    }

    private func nextStep(in workspace: WorkspaceDescriptor.ID) -> Step {
        if part == .terminal { return step.terminal(visible: controller.quakeTerminalController.visible) }
        let manager = controller.workspaceManager
        guard controller.monitorForInteraction()?.id == display.monitor.id else { return .focusHere }
        if let token = manager.selectedManagedToken, manager.windowMode(for: token) == .floating,
           part != .find || hasAnotherWorkspaceWindow
        {
            let needed = part == .find ? 1 : 2
            return manager.windowQueries.tokens(in: workspace, mode: .tiling).count < needed ? .needWindow : .focusHere
        }
        switch part {
        case .together:
            return display.isScrolling ? scrollingStep(in: workspace) : splitStep(in: workspace)
        case .columns:
            guard display.isScrolling else { return .needColumns }
            return scrollingStep(in: workspace)
        case .find: return findStep(in: workspace, palette: paletteVisible ? controller.commandPaletteController : nil)
        default: return .done
        }
    }

    var command: HotkeyCommand? {
        switch step {
        case let .join(direction):
            if display.isScrolling, !controller.settings.niri.moveWindowStacksIntoColumn {
                let earlier = direction == .left || direction == .down
                return .windowMovement(earlier ? .consumeOrExpelLeft : .consumeOrExpelRight)
            }
            return .move(direction)
        case .tabs: return .column(.toggleTabbed)
        case let .separate(direction): return .move(direction)
        case .grow,
             .shrink: return .sizing(.resizeContainerPrimarySpan(grow: step == .grow))
        case .openPalette:
            return controller.settings.commandPalette.unifiedModes == nil ? .openCommandPaletteMode(.windows)
                : .openCommandPalette
        case .showTerminal,
             .hideTerminal: return .presentation(.quakeTerminal)
        default: return nil
        }
    }

    var shortcut: HotkeyTrigger? {
        if case .bring = step {
            return controller.presentationShortcuts().chords(for: .paletteShortcut(.alternate)).first
                .map(HotkeyTrigger.chord)
        }
        guard let command else { return nil }
        return display.trigger(for: command)
            ?? (step == .openPalette ? display.trigger(for: .openCommandPalette) : nil)
    }

    func perform() {
        let expected = step
        refresh()
        guard card != nil, expected == step else { return }
        if step == .needWindow {
            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser)
        } else if let command {
            _ = controller.commandHandler.performCommand(command)
        }
    }
}

extension TourTrial {
    private func scrollingStep(in workspace: WorkspaceDescriptor.ID) -> Step {
        let state = controller.workspaceManager.niriViewportState(for: workspace)
        guard let engine = controller.niriEngine,
              let window = engine.projectedSelectedWindow(state: state, in: workspace),
              let column = engine.column(of: window)
        else { return .needWindow }
        let columns = engine.projectedColumns(in: workspace)
        guard let index = columns.firstIndex(where: { $0.column === column }) else { return .needWindow }
        if part == .columns {
            guard columns.count > 1 else {
                size = nil
                return .needWindow
            }
            return sizingStep(column)
        }
        let mate = columns[index].windows.first { $0.token != window.token }
        if let result = groupStep(window.token, with: mate?.token, tabbed: column.isTabbed, in: workspace) {
            return result
        }
        guard columns.count > 1 else { return .needWindow }
        let geometry = controller.columnSizingGeometry(on: display.monitor, usesLiveBackingScale: false)
        for target in stride(from: index - 1, through: index + 1, by: 2) where columns.indices.contains(target) {
            let next = columns[target].column
            guard engine.columnCanAcceptTransfer(next, adding: window, in: workspace, geometry: geometry)
            else { continue }
            return join(target < index ? (vertical ? .down : .left) : (vertical ? .up : .right))
        }
        return .noRoom
    }

    private func sizingStep(_ column: NiriContainer) -> Step {
        let vertical = vertical
        let span = vertical ? column.settledHeight : column.settledWidth
        defer { size = Size(id: column.id, span: span, vertical: vertical) }
        guard let size, size.id == column.id, size.vertical == vertical, size.span > 0, span > 0 else { return .grow }
        if step == .shrink { return span < size.span ? .done : .shrink }
        return span > size.span ? .shrink : .grow
    }

    private func splitStep(in workspace: WorkspaceDescriptor.ID) -> Step {
        guard let engine = controller.dwindleEngine, let token = engine.projectedActiveToken(in: workspace),
              let tile = engine.tileSnapshot(for: token, in: workspace)
        else { return .needWindow }
        let mate = tile.members.first { $0.token != token }
        if let result = groupStep(token, with: mate?.token, tabbed: true, in: workspace) { return result }
        let directions: InlineArray<4, Direction> = vertical ? [.up, .down, .left, .right] : [.left, .right, .up, .down]
        for index in directions.indices {
            let direction = directions[index]
            if engine.findGeometricNeighbor(from: token, direction: direction, in: workspace) != nil {
                return join(direction)
            }
        }
        return .needWindow
    }

    private func groupStep(
        _ token: WindowToken, with other: WindowToken?, tabbed: Bool, in workspace: WorkspaceDescriptor.ID
    ) -> Step? {
        defer {
            member = token
            neighbor = other
        }
        if member != token ||
            (display.isScrolling && outward.primaryStep(for: vertical ? .vertical : .horizontal) == nil)
        {
            outward = vertical ? .up : .right
        }
        if other != nil { return tabbed ? .separate(outward) : .tabs }
        if case .separate = step, member == token, let neighbor,
           controller.workspaceManager.entry(for: neighbor)?.workspaceId == workspace { return .done }
        return nil
    }

    private func join(_ direction: Direction) -> Step {
        outward = switch direction {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
        return .join(direction)
    }
}

extension TourTrial {
    var paletteVisible: Bool {
        part == .find && controller.commandPaletteController.isVisible
    }

    func findStep(in workspace: WorkspaceDescriptor.ID, palette: CommandPaletteController?) -> Step {
        if hasBroughtWindow { return .done }
        guard let palette else {
            if controller.summonAnchorToken(in: workspace) == nil, hasAnotherWorkspaceWindow { return .needWindow }
            return .openPalette
        }
        if case .bring = step, anchor?.workspaceId == workspace { return step }
        let manager = controller.workspaceManager
        let windows = palette.windows.filter {
            manager.workspace(for: $0.id) != workspace && palette.allowsWindowAlternateAction($0)
        }
        guard let example = windows.first else { return .done }
        guard let focus = palette.focusSession.summonAnchor, focus.workspaceId == workspace,
              manager.windowMode(for: focus.token) == .tiling else { return .focusHere }
        anchor = focus
        candidates = windows.map(\.id)
        let name = controller.settings.workspaces.displayName(for: example.workspaceName)
        return .bring("\(example.appName) on workspace \(name)")
    }

    private var hasBroughtWindow: Bool {
        guard let anchor else { return false }
        let workspace = anchor.workspaceId
        let manager = controller.workspaceManager
        guard manager.workspace(for: anchor.token) == workspace else { return false }
        return candidates.contains { token in
            guard manager.workspace(for: token) == workspace else { return false }
            if manager.activeLayoutKind(for: workspace) == .dwindle {
                guard let engine = controller.dwindleEngine,
                      let node = engine.findNode(for: token, in: workspace),
                      let other = engine.findNode(for: anchor.token, in: workspace)
                else { return false }
                return node.sibling() === other
            }
            guard let engine = controller.niriEngine else { return false }
            let columns = engine.projectedColumns(in: workspace)
            guard let index = columns.firstIndex(where: { column in
                column.windows.contains { $0.token == anchor.token }
            }), columns.indices.contains(index + 1) else { return false }
            return columns[index + 1].windows.contains { $0.token == token }
        }
    }

    var hasAnotherWorkspaceWindow: Bool {
        let manager = controller.workspaceManager
        let here = display.workspaceId
        return manager.windowQueries.containsEntry {
            $0.workspaceId != here && $0.mode == .tiling && $0.layoutReason == .standard
                && !manager.isAppHidden(pid: $0.pid)
        }
    }
}
