// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsPinnedView: View {
    static let rowHeight: CGFloat = 90
    private static let space = "settings board"

    let context: SettingsControlContext
    let pins: SettingsPins
    let apps: SettingsApps
    let monitors: [Monitor]
    @Bindable var navigation: SettingsNavigationModel
    @State private var width: CGFloat = 0
    @State private var pull: SettingsPinPull?

    var body: some View {
        let shown = pins.shown(in: context.settings).pulled(pull)
        SettingsTabPage(title: "My controls") {
            if !shown.isEmpty {
                Button { withAnimation(.snappy) { navigation.editPins() } } label: {
                    Label("Edit Pins", systemImage: "slider.horizontal.3").settingsHeaderButton()
                }
                .buttonStyle(.plain)
            }
        } content: {
            if shown.isEmpty {
                SettingsNoPins(pins: pins) { navigation.editPins() }
            } else {
                let displays = SettingsBlockDisplays(
                    context: context, monitors: monitors, pinned: shown.compactMap(\.display)
                )
                SettingsGrid(rowHeight: Self.rowHeight) {
                    ForEach(shown) { pin in block(pin, displays: displays) }
                }
                .coordinateSpace(.named(Self.space))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            }
        }
    }

    private func block(_ pin: SettingsPin, displays: SettingsBlockDisplays) -> some View {
        let scene = SettingsBlockScene(
            pin: pin, context: displays.context(context, for: pin), monitors: monitors, displays: displays, apps: apps,
            open: { navigation.request(pin.block.route(on: pin.display)) },
            replace: { next in withAnimation(.snappy) { pins.replace(next) } }
        )
        return SettingsPinTile(scene: scene)
            .contextMenu {
                SettingsPinMenu(pin: pin, pins: pins)
                Divider()
                if scene.isForOneDisplay, scene.displays.canDiffer {
                    Menu("Display") { SettingsDisplayChoices(scene: scene) }
                }
                Button("Edit Pins") { withAnimation(.snappy) { navigation.editPins() } }
                Button("Open \(pin.block.route(on: pin.display).pageTitle)", action: scene.open)
            }
            .overlay {
                SettingsPinCorner(
                    pin: pin, pins: pins, board: $width, rowHeight: Self.rowHeight, space: Self.space, pull: $pull,
                    isQuiet: true
                )
            }
            .settingsGridSpan(pin.size.span)
            .zIndex(pull?.pin == pin.id ? 1 : 0)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
    }
}

struct SettingsPinTile: View {
    private struct Content: View, @MainActor Equatable {
        let scene: SettingsBlockScene

        var body: some View {
            SettingsBlockContent(scene: scene)
        }
    }

    static let smallPadding: CGFloat = 14

    let scene: SettingsBlockScene

    var body: some View {
        Content(scene: scene)
            .equatable()
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .settingsPanel(tint: scene.block.tint)
            .contentShape(.rect(cornerRadius: SettingsPanel.cornerRadius))
    }

    private var padding: CGFloat {
        switch scene.pin.size {
        case .icon: 0
        case .mini: Self.smallPadding
        case .small,
             .wide,
             .large: SettingsPanel.padding
        }
    }
}

struct SettingsPinMenu: View {
    let pin: SettingsPin
    let pins: SettingsPins

    var body: some View {
        if pin.block.sizes.count > 1 {
            Picker("Size", selection: Binding(
                get: { pin.size }, set: { size in withAnimation(.snappy) { pins.resize(pin.id, to: size) } }
            )) {
                ForEach(pin.block.sizes, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        Button("Remove", role: .destructive) { withAnimation(.snappy) { pins.remove(pin.id) } }
    }
}

struct SettingsNoPins: View {
    let pins: SettingsPins
    let edit: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "pin").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text("Pin the settings you change most, and they’re the first thing you see here.")
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            HStack(spacing: 10) {
                Button("Add a Pin") { withAnimation(.snappy) { edit() } }.buttonStyle(.glassProminent)
                Button("Put the First Pins Back") { withAnimation(.snappy) { pins.putFirstPinsBack() } }
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 90)
    }
}

struct SettingsTabPage<Action: View, Content: View>: View {
    static var horizontalPadding: CGFloat {
        24
    }

    let title: String
    @ViewBuilder let action: Action
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(title).font(.system(size: 27, weight: .bold))
                    Spacer()
                    action
                }
                .frame(minHeight: 34)
                content
            }
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.top, 14)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.never)
        .scrollEdgeEffectStyle(.soft, for: .all)
    }
}

extension View {
    func settingsHeaderButton() -> some View {
        fontWeight(.medium)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(.primary.opacity(0.09), in: .capsule)
            .overlay { Capsule().strokeBorder(.primary.opacity(0.1)) }
            .contentShape(.capsule)
    }
}
