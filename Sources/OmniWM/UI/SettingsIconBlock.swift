// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct SettingsIconBlock: View {
    let scene: SettingsBlockScene

    var body: some View {
        let context = scene.context
        switch scene.block {
        case .border: button(context.borderOn)
        case .movement:
            button(context.animations)
                .disabled(context.controller.motionPolicy.systemReducesMotion)
        case .focusFollowsMouse: button(context.focusFollowsMouse)
        case .startAtLogin: SettingsLoginIcon(scene: scene)
        case let .control(key):
            switch context.value(of: key) {
            case let .toggle(field),
                 let .overscroll(field, _): button(field)
            default: EmptyView()
            }
        case .shortcut,
             .appRule: EmptyView()
        }
    }

    private func button(_ field: SettingsField<Bool>) -> some View {
        SettingsIconButton(scene: scene, isOn: field.value) {
            withAnimation(.snappy) { scene.context.choose(!field.read(), in: field) }
        }
    }
}

private struct SettingsLoginIcon: View {
    let scene: SettingsBlockScene
    @State private var loginItems = LoginItemManager()

    var body: some View {
        SettingsIconButton(scene: scene, isOn: loginItems.isEnabled) {
            guard !loginItems.isRefreshing else { return }
            if loginItems.requiresApproval {
                LoginItemManager.openLoginItemsSettings()
            } else {
                let enabled = !loginItems.isEnabled
                Task { await loginItems.setEnabled(enabled) }
            }
        }
        .task { await loginItems.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await loginItems.refresh() }
        }
    }
}

private struct SettingsIconButton: View {
    let scene: SettingsBlockScene
    let isOn: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: scene.block.icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(scene.block.tint.color))
                    .frame(height: 24)
                Spacer(minLength: 0)
                Text(scene.title)
                    .font(.system(size: scene.pin.display == nil ? 12 : 11, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .multilineTextAlignment(.leading)
                    .lineLimit(scene.pin.display == nil ? 2 : 1).minimumScaleFactor(0.85)
                if let display = scene.pin.display {
                    Text(scene.displays.name(scene.displays.target(display)))
                        .font(.system(size: 11))
                        .foregroundStyle(isOn ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                        .lineLimit(1).minimumScaleFactor(0.85).truncationMode(.middle)
                }
            }
            .padding(SettingsPinTile.smallPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                if isOn { RoundedRectangle(cornerRadius: SettingsPanel.cornerRadius).fill(scene.block.tint.badge) }
            }
            .contentShape(.rect(cornerRadius: SettingsPanel.cornerRadius))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
                SettingsCodeMark(mark: scene.mark, compactColor: isOn ? .white : .link)
                SettingsOpenArrow(scene: scene, isOnColor: isOn)
            }
            .padding(SettingsPinTile.smallPadding)
        }
        .help(help)
    }

    private var help: String {
        let state = "\(scene.title): \(isOn ? "On" : "Off")"
        return scene.isForOneDisplay && scene.displays.canDiffer ? "\(state) · \(scene.displayName)" : state
    }
}

extension SettingsControlKey {
    static let switches: Set<Self> = [
        .fullScreenMargins, .shrinkToFit, .stackMoved, .centerSingle, .clickWithoutScrolling, .loop, .keepEnds,
        .edgePreviews, .overscroll, .edgeSpace, .keepOpenSizes, .keepPulledSizes, .keepMovedSizes, .keepChangedSizes,
        .smartSplit, .stableRoot, .splitSharedSpace, .animations, .slidePictures, .slideWorkspaces, .tabRailIcons,
        .borderOn, .borderAbove, .borderFade, .inactiveBorderOn, .glowOn, .dimOn, .mouseFocus, .mouseRaise,
        .mouseOnlyVisible, .mouseEdge, .titleBarClick,
        .edgeMasks, .naturalDirection, .overviewOn, .overviewInvert, .overviewMatch, .switcherOn, .switcherFooter,
        .paletteExpanded, .paletteUnified, .palettePasteOnEnter,
        .quakeOn, .quakeOwnPlace, .quakeOwnOpacity, .tileSettings, .updateChecks, .weatherService,
        .lyricsService, .externalClaims, .automation, .statusItem, .statusAllDisplays, .statusBadges, .statusNumber,
        .statusAppName, .statusLayout, .statusIcon, .menuControls, .menuControlHelp, .menuItems, .workspaceWrap,
        .workspaceBack, .restoreWindows, .scratchpadHide, .scratchpadBlur, .arrangeDisplays, .focusAcross, .moveAcross,
        .followWindow,
        .mouseWarp, .constrainPointer, .customMap, .shortcuts, .capsLockTap, .pausePaste, .explainSecure,
        .barOn, .barFullWidth, .barOverDock, .barReserve, .barAutoHide, .barEdge, .barFullScreen, .barItemBoxes,
        .barHighlights, .barLabels, .barHideEmpty, .barFloating, .barGroupApps, .barPreviews, .barStats, .islandOn
    ]
}
