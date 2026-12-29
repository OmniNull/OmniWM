// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

private struct SettingsPinPosition: ViewModifier {
    let drag: SettingsPinDrag

    func body(content: Content) -> some View {
        content.position(drag.center)
    }
}

private struct SettingsPinFlight: ViewModifier {
    var offset = CGSize.zero
    var isLifted = true

    func body(content: Content) -> some View {
        content
            .background(.background, in: .rect(cornerRadius: SettingsPanel.cornerRadius))
            .shadow(color: .black.opacity(isLifted ? 0.35 : 0), radius: 18, y: 10)
            .offset(offset)
    }

    static func landing(from offset: CGSize) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(active: Self(offset: offset), identity: Self(isLifted: false)), removal: .identity
        )
    }
}

struct SettingsPinEditor: View {
    static let rowHeight = SettingsPinnedView.rowHeight
    private static let smallestGallery: CGFloat = 320
    private static let boardMargins: CGFloat = 92
    private static let galleryShare: CGFloat = 0.42

    let context: SettingsControlContext
    let pins: SettingsPins
    let apps: SettingsApps
    let monitors: [Monitor]
    @Bindable var navigation: SettingsNavigationModel
    @State private var width: CGFloat = 0
    @State private var boardHeight: CGFloat = 0
    @State private var pull: SettingsPinPull?
    @State private var drag = SettingsPinDrag()
    @GestureState private var tracking = false

    var body: some View {
        let shown = pins.shown(in: context.settings).pulled(pull)
        let displays = SettingsBlockDisplays(
            context: context, monitors: monitors, pinned: shown.compactMap(\.display)
        )
        GeometryReader { geometry in
            let height = geometry.size.height
            let used = drag.lift?.originalHeight ?? boardHeight
            let galleryHeight = max(Self.smallestGallery, height * Self.galleryShare, height - used - Self.boardMargins)
            let isDragging = drag.lift != nil
            ScrollViewReader { proxy in
                SettingsTabPage(title: "My controls") { actions } content: {
                    grid(shown, displays: displays)
                }
                .modifier(SettingsPinScrolling(drag: drag))
                .contentMargins(.bottom, galleryHeight, for: .scrollContent)
                .onChange(of: pins.lastAdded) { _, added in
                    if let added { withAnimation(.snappy) { proxy.scrollTo(added, anchor: .center) } }
                }
                .onChange(of: drag.lift?.movingID) { old, new in
                    if let old, new == nil, drag.returnOffset == nil { proxy.scrollTo(old) }
                }
            }
            .overlay(alignment: .bottom) {
                SettingsPinGallery(
                    context: context, pins: pins, apps: apps, monitors: monitors, displays: displays,
                    navigation: navigation, drag: drag, tracking: $tracking
                )
                .frame(height: galleryHeight)
                .offset(y: isDragging ? galleryHeight : 0)
                .animation(.snappy, value: isDragging)
            }
            .overlay(alignment: .topLeading) { dragged(displays) }
            .coordinateSpace(.named(SettingsPinDrag.space))
            .onChange(of: geometry.size, initial: true) { _, size in drag.resize(size) }
            .clipped()
        }
        .onChange(of: tracking) { _, active in
            if !active { drag.reset() }
        }
        .background {
            Button("Done") {
                if drag.lift != nil { drag.cancel() }
                else if !drag.cancelled { navigation.finishEditingPins() }
            }
            .keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private func dragging(_ pin: SettingsPin) -> SettingsPinLift {
        SettingsPinLift(pin: pin, source: nil, drag: drag, tracking: $tracking, pins: pins, settings: context.settings)
    }

    private var actions: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                SettingsGrip()
                Text("Drag to arrange, pull the corner to resize")
            }
            .foregroundStyle(.secondary)
            Menu {
                Button("Put the First Pins Back") { withAnimation(.snappy) { pins.putFirstPinsBack() } }
                Button("Remove All Pins", role: .destructive) { withAnimation(.snappy) { pins.removeAll() } }
                    .disabled(pins.pins.isEmpty)
            } label: {
                Image(systemName: "ellipsis").settingsHeaderButton()
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        }
    }

    private func grid(_ shown: [SettingsPin], displays: SettingsBlockDisplays) -> some View {
        VStack(spacing: 0) {
            if shown.isEmpty, drag.lift == nil {
                Text("No pins yet. Add the first one below.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
            }
            SettingsGrid(rowHeight: Self.rowHeight) {
                ForEach(drag.arranged(shown)) { pin in
                    let landing = drag.landing?.pin == pin.id ? drag.landing : nil
                    ZStack {
                        if drag.lift?.pin.id == pin.id {
                            RoundedRectangle(cornerRadius: SettingsPanel.cornerRadius)
                                .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                                .opacity(0.7)
                        } else {
                            tile(pin, displays: displays)
                                .overlay { badges(pin) }
                                .transition(SettingsPinFlight.landing(from: landing?.offset ?? .zero))
                        }
                    }
                    .gesture(dragging(pin))
                    .settingsGridSpan(pin.size.span)
                    .zIndex(landing != nil ? 2 : pull?.pin == pin.id ? 1 : 0)
                    .id(pin.id)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SettingsPinDrag.space)) } action: { frame in
                if width != frame.width { width = frame.width }
                drag.layout(frame)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { boardHeight = $0 }
    }

    private func tile(_ pin: SettingsPin, displays: SettingsBlockDisplays) -> some View {
        SettingsPinTile(scene: SettingsBlockScene(
            pin: pin, context: displays.context(context, for: pin), monitors: monitors, displays: displays, apps: apps,
            open: {}, replace: { _ in }
        ))
        .allowsHitTesting(false)
        .environment(\.settingsIsEditing, true)
        .contentShape(.rect(cornerRadius: SettingsPanel.cornerRadius))
        .contextMenu { SettingsPinMenu(pin: pin, pins: pins) }
    }

    private func badges(_ pin: SettingsPin) -> some View {
        ZStack {
            SettingsPinBadge(icon: "minus", help: "Remove") {
                withAnimation(.snappy) { pins.remove(pin.id) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(-SettingsPinBadge.overlap)
        .overlay {
            SettingsPinCorner(
                pin: pin, pins: pins, board: $width, rowHeight: Self.rowHeight, space: SettingsPinDrag.space,
                pull: $pull
            )
        }
    }

    @ViewBuilder private func dragged(_ displays: SettingsBlockDisplays) -> some View {
        if let lift = drag.held {
            let size = SettingsGrid.size(of: lift.pin.size.span, in: width, rowHeight: Self.rowHeight)
            tile(lift.pin, displays: displays)
                .frame(width: size.width, height: size.height)
                .modifier(SettingsPinFlight())
                .modifier(SettingsPinPosition(drag: drag))
                .opacity(drag.landing?.offset == nil ? 1 : 0)
                .animation(nil, value: drag.landing?.offset == nil)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }
}

struct SettingsGrip: View {
    var body: some View {
        Grid(horizontalSpacing: 3.5, verticalSpacing: 3.5) {
            ForEach(0 ..< 3) { _ in
                GridRow {
                    Circle().frame(width: 3, height: 3)
                    Circle().frame(width: 3, height: 3)
                }
            }
        }
    }
}

struct SettingsPinBadge: View {
    nonisolated static let overlap: CGFloat = 9

    let icon: String
    let help: String
    var isAccent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isAccent ? AnyShapeStyle(.white) : AnyShapeStyle(.background))
                .frame(width: 24, height: 24)
                .background(isAccent ? AnyShapeStyle(.tint) : AnyShapeStyle(.foreground.opacity(0.86)), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
