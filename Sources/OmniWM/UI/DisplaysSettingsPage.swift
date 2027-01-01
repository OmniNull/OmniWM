// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct DisplaysSettingsPage: View {
    static let hiding = SettingsGroup(
        title: "Hidden windows", icon: "eye.slash", tint: .blue, keys: [.arrangeDisplays], otherAnchors: ["Displays"]
    )
    static let order = SettingsGroup(
        title: "Which one is first", icon: "list.number", tint: .mint, otherAnchors: ["Monitor Roles"]
    )
    static let map = SettingsGroup(title: "Your own map", icon: "map", tint: .pink, keys: [.customMap])

    static let groups = [
        SettingsGroup(
            title: "Between displays", icon: "arrow.left.arrow.right", tint: .purple,
            keys: [.focusAcross, .moveAcross, .followWindow]
        ),
        SettingsGroup(
            title: "Pointer", icon: "cursorarrow", tint: .orange,
            keys: [.mouseWarp, .lineUp, .warpMargin, .constrainPointer]
        ),
        hiding, order, map
    ]

    let settings: SettingsStore
    let controller: WMController
    @Bindable var navigation: SettingsNavigationModel
    @State private var monitors = Monitor.sortedByPosition(Monitor.current())
    @State private var selection: OutputId?
    @State private var isSettingUp = false

    var body: some View {
        let context = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        let displays = SettingsDisplays(monitors: monitors, settings: settings, selection: selection)
        SettingsPlacesFrame { height in
            SettingsDesk(
                displays: displays, controller: controller, height: height, select: select,
                setUp: { isSettingUp = true }
            )
        } card: {
            if let monitor = displays.selected {
                SettingsDisplayCard(monitor: monitor, displays: displays, context: context).id(OutputId(from: monitor))
            }
        } list: {
            SettingsGroupList(
                groups: Self.groups, context: context, navigation: navigation,
                extra: { group in
                    if group == Self.hiding {
                        SettingsArrangerStatus(
                            arranger: controller.serviceLifecycleManager.displayArranger,
                            enabled: settings.monitors.arrangesAutomatically
                        )
                    } else if group == Self.order {
                        SettingsDisplayOrder(displays: displays, context: context)
                    } else if group == Self.map, settings.monitors.routingMode == .custom {
                        SettingsDisplayMap(displays: displays, context: context, select: select)
                    }
                },
                after: { _ in EmptyView() }
            )
        }
        .onChange(of: navigation.route, initial: true) { _, route in
            guard let id = route.itemID else { return }
            selection = monitors.map(OutputId.init(from:)).first { $0.routeID == id }
        }
        .onChange(of: navigation.hasPendingMonitorSetupPresentation, initial: true) { _, isPending in
            if isPending, navigation.consumeMonitorSetupPresentationRequest() { isSettingUp = true }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            monitors = Monitor.sortedByPosition(Monitor.current())
        }
        .sheet(isPresented: $isSettingUp) {
            MonitorSetupGuide(
                settings: settings, controller: controller, monitors: monitors, onFinish: { isSettingUp = false },
                onSkip: { isSettingUp = false }
            )
        }
    }

    private func select(_ id: Monitor.ID) {
        selection = monitors.first { $0.id == id }.map(OutputId.init(from:))
    }
}

private struct SettingsDesk: View {
    let displays: SettingsDisplays
    let controller: WMController
    let height: CGFloat
    let select: (Monitor.ID) -> Void
    let setUp: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsCardTitle(title: "On your desk", icon: "display.2", tint: .blue)
                Spacer()
                Button(action: MonitorSetupSystemSettings.openArrangement) {
                    Text("Display Settings…").settingsHeaderButton()
                }
                .help("Move them the way they stand in macOS")
                Button(action: setUp) { Text("Set Up Displays…").settingsHeaderButton() }
                    .help("Step by step: how they stand and where your workspaces live")
            }
            .buttonStyle(.plain)
            GeometryReader { geometry in
                let frames = MonitorArrangementGeometry.canvasRects(
                    forFramesYUp: displays.monitors.map(\.deskFrame), in: geometry.size, padding: 0
                )
                ForEach(Array(zip(displays.monitors, frames)), id: \.0.id) { monitor, frame in
                    screen(monitor, size: frame.insetBy(dx: 3, dy: 3).size)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
            .frame(height: height * 1.5)
        }
        .padding(16)
        .settingsPanel(cornerRadius: 22, tint: .blue)
    }

    private func screen(_ monitor: Monitor, size: CGSize) -> some View {
        let isSelected = monitor.id == displays.selected?.id
        return Button { select(monitor.id) } label: {
            SettingsDisplayPicture(
                scene: SettingsDisplayScene(
                    monitor: monitor, layout: controller.settings.workspaces.usualLayout, controller: controller,
                    isDark: colorScheme == .dark
                ),
                width: size.width, shape: .screen(height: size.height)
            )
            .equatable()
            .overlay {
                RoundedRectangle(cornerRadius: min(12, size.height / 6))
                    .strokeBorder(.tint, lineWidth: isSelected ? 3 : 0)
            }
            .overlay(alignment: .bottom) {
                Text(displays.name(of: monitor))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: .capsule)
                    .padding(6)
            }
            .opacity(displays.isManaged(monitor) ? 1 : 0.5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsArrangerStatus: View {
    let arranger: DisplayArranger
    let enabled: Bool

    var body: some View {
        if enabled || arranger.status != .off {
            HStack {
                Label(arranger.status.text, systemImage: arranger.status.icon)
                    .foregroundStyle(arranger.status.color)
                Spacer()
                if let title = arranger.status.retryTitle { Button(title) { arranger.resume() } }
            }
            .font(.callout)
        }
    }
}
