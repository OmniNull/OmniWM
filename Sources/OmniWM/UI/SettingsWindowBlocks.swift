// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsLayoutMenu: View {
    let scene: SettingsBlockScene

    var body: some View {
        if case let .control(key) = scene.block, scene.isWide {
            Menu {
                Button("Scrolling columns") { replace(.oneWindow) }
                Button("Splits") { replace(.splitOneWindow) }
            } label: {
                HStack(spacing: 6) {
                    Text(key == .splitOneWindow ? "Splits" : "Scrolling columns")
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func replace(_ key: SettingsControlKey) {
        var pin = scene.pin
        pin.block = .control(key)
        scene.replace(pin)
    }
}

struct SettingsMenuLabel: View {
    let text: String
    var fills = false

    var body: some View {
        HStack(spacing: 8) {
            Text(text).lineLimit(1)
            if fills { Spacer(minLength: 0) }
            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(.primary.opacity(0.09), in: .capsule)
        .overlay { Capsule().strokeBorder(.primary.opacity(0.1)) }
        .contentShape(.capsule)
    }
}

struct SettingsOneWindowMenu: View {
    private static let shares = [33, 50, 67]

    let field: SettingsField<SingleWindowFit>
    let modes: [SingleWindowFit.Mode]
    let scene: SettingsBlockScene
    var fills = false
    @Environment(SettingsNavigationModel.self) private var navigation: SettingsNavigationModel?

    var body: some View {
        Menu {
            Button("Fills the screen") { choose(.fill) }
            ForEach(Self.shares, id: \.self) { share in
                Button("\(share) % of the width") { choose(.widthPercent, share: share) }
            }
            if modes.contains(.containerPrimarySpan) { Button("Stays a column") { choose(.containerPrimarySpan) } }
            Divider()
            Button("Another size…") {
                if let navigation, let display = scene.pin.display {
                    navigation.request(scene.block.route(on: display))
                } else {
                    scene.open()
                }
            }
        } label: {
            SettingsMenuLabel(text: field.value.shortLabel, fills: fills)
                .help(field.value.shortLabel)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .settingsField(field.mark)
    }

    private func choose(_ mode: SingleWindowFit.Mode, share: Int? = nil) {
        var fit = field.read()
        fit.mode = mode
        if let share { fit.widthPercent = share }
        withAnimation(.snappy) { scene.context.choose(fit, in: field) }
    }
}

extension SingleWindowFit {
    var shortLabel: String {
        switch mode {
        case .fill: "Fill"
        case .widthPercent: "\(widthPercent) %"
        case .custom: serialized.replacingOccurrences(of: "x", with: " × ")
        case .containerPrimarySpan: "Column"
        }
    }
}

struct SettingsNewColumnMenu: View {
    private static let shares = [0.33, 0.5, 0.67, 1]

    let field: SettingsField<NiriContainerPrimarySpanOverride>
    let column: SettingsNewColumn
    let scene: SettingsBlockScene

    var body: some View {
        Menu {
            Button("Auto") { choose(.auto) }
            Button("App’s own") { choose(.app) }
            Divider()
            ForEach(Self.shares, id: \.self) { share in
                Button("\(Int((share * 100).rounded())) %") { choose(.custom(share)) }
            }
            Divider()
            Button("Another width…", action: scene.open)
        } label: {
            SettingsMenuLabel(text: column.shortLabel(field.value), fills: true)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .settingsField(field.mark)
    }

    private func choose(_ span: NiriContainerPrimarySpanOverride) {
        withAnimation(.snappy) { scene.context.choose(span, in: field) }
    }
}

extension SettingsNewColumn {
    func shortLabel(_ span: NiriContainerPrimarySpanOverride) -> String {
        switch span {
        case .auto: "Auto, \(Int((automatic * 100).rounded())) %"
        case .app: "App’s own"
        case .custom: "\(Int(span.percent)) %"
        }
    }
}

extension SettingsBlockScene {
    var pair: (first: Self, second: Self)? {
        guard isWide, pin.display == nil, displays.canDiffer, monitors.count > 1,
              let first = monitors.first(where: \.isMain) ?? monitors.first,
              let second = monitors.first(where: { $0.id != first.id }) else { return nil }
        return (on(OutputId(from: first)), on(OutputId(from: second)))
    }

    var displayName: String {
        scope
    }
}

struct SettingsBlockPicture: View {
    enum Subject {
        case one(SingleWindowFit)
        case columns(Int)
        case width(Double)
        case margins(SettingsMargins)
    }

    let scene: SettingsBlockScene
    let subject: Subject
    var artwork: SettingsDisplayPicture.Artwork = .editor
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let display = illustration()
        GeometryReader { geometry in
            SettingsDisplayPicture(
                scene: display, width: geometry.size.width,
                shape: .screen(height: geometry.size.height, artwork: artwork)
            )
            .equatable()
        }
    }

    private func illustration() -> SettingsDisplayScene {
        let context = scene.context
        let monitor = context.target?.monitor ?? scene.monitors.first(where: \.isMain) ?? scene.monitors.first
        let size = monitor?.frame.size ?? CGSize(
            width: SingleWindowFit.defaultWidth,
            height: SingleWindowFit.defaultHeight
        )
        let bounds = CGRect(origin: .zero, size: size)
        let unit = size.width / 200
        var frame = bounds.insetBy(dx: size.width * 0.035, dy: size.height * 0.09)
        let windows: SettingsDisplayScene.Windows
        switch subject {
        case let .one(fit):
            windows = .single(fit, columnSpan: fit.mode == .containerPrimarySpan ? columnShare : 1)
        case let .columns(count):
            windows = .columns(visible: count == 0 ? nil : count, span: count == 0 ? columnShare : 1)
        case let .width(share):
            windows = .columns(visible: nil, span: share)
        case let .margins(edges):
            let scale = min(size.width, size.height) / 480
            frame.origin.x += edges.left * scale
            frame.origin.y += edges.top * scale
            frame.size.width -= (edges.left + edges.right) * scale
            frame.size.height -= (edges.top + edges.bottom) * scale
            windows = .single(.fullScreen, columnSpan: 1)
        }
        var border = BorderConfig.from(settings: context.settings, isDark: colorScheme == .dark)
        border.width *= unit / 4
        return SettingsDisplayScene(
            displaySize: size, workingFrame: frame, menuBarHeight: 0, isLaptop: false, hasNotch: false,
            orientation: monitor.map { context.settings.monitors.effectiveOrientation(for: $0) } ?? .horizontal,
            windows: windows, gap: 4 * unit, border: border
        )
    }

    private var columnShare: Double {
        let column = SettingsNewColumn(context: scene.context)
        return column.resolved.defaultContainerPrimarySpan ?? column.automatic
    }
}

struct SettingsPictureBlock<Controls: View>: View {
    let scene: SettingsBlockScene
    let subject: SettingsBlockPicture.Subject
    @ViewBuilder let controls: Controls

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsBlockHeader(scene: scene)
            if scene.isWide {
                HStack(spacing: SettingsGrid.spacing) {
                    SettingsBlockPicture(scene: scene, subject: subject)
                    VStack(alignment: .leading, spacing: 20) {
                        SettingsBlockDisplayMenu(scene: scene)
                        controls
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                SettingsBlockDisplayMenu(scene: scene)
                SettingsBlockPicture(scene: scene, subject: subject)
                controls
            }
        }
    }
}

struct SettingsOneWindowBlock: View {
    let scene: SettingsBlockScene
    let key: SettingsControlKey

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsBlockHeader(
                scene: scene,
                title: scene.isWide ? scene.block.title(in: scene.context.settings, apps: scene.apps) : nil
            ) { SettingsLayoutMenu(scene: scene) }
            SettingsOneWindowContent(scene: scene, key: key)
        }
    }
}

struct SettingsOneWindowContent: View {
    let scene: SettingsBlockScene
    let key: SettingsControlKey

    var body: some View {
        if let pair = scene.pair {
            HStack(alignment: .top, spacing: 14) {
                display(pair.first, artwork: .editor)
                display(pair.second, artwork: .reader)
            }
        } else if case let .oneWindow(field, modes) = scene.context.value(of: key) {
            VStack(alignment: .leading, spacing: 10) {
                SettingsBlockPicture(scene: scene, subject: .one(field.value))
                HStack(spacing: 4) {
                    SettingsBlockDisplayMenu(scene: scene)
                    Spacer(minLength: 0)
                    SettingsOneWindowMenu(field: field, modes: modes, scene: scene)
                }
            }
        }
    }

    @ViewBuilder private func display(_ one: SettingsBlockScene, artwork: SettingsDisplayPicture.Artwork) -> some View {
        if case let .oneWindow(field, modes) = one.context.value(of: key) {
            let name = one.displayName
            VStack(spacing: 10) {
                SettingsBlockPicture(scene: one, subject: .one(field.value), artwork: artwork)
                HStack(spacing: 6) {
                    Image(systemName: "display").foregroundStyle(.secondary)
                    Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        .help(name)
                    Spacer(minLength: 0)
                    SettingsOneWindowMenu(field: field, modes: modes, scene: one)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct SettingsMarginsBlock: View {
    let margins: SettingsMargins
    let edges: [SettingsEdge]
    let scene: SettingsBlockScene

    var body: some View {
        VStack(spacing: 6) {
            SettingsBlockHeader(scene: scene) { SettingsBlockDisplayMenu(scene: scene) }
            SettingsMarginsContent(margins: margins, edges: edges, scene: scene)
        }
    }
}

struct SettingsMarginsContent: View {
    static let range = SettingsNumberRange(range: 0 ... 64, unit: "px")

    let margins: SettingsMargins
    let edges: [SettingsEdge]
    let scene: SettingsBlockScene

    var body: some View {
        HStack(spacing: 0) {
            edge("Left")
            line.frame(height: 1)
            VStack(spacing: 0) {
                edge("Top")
                line.frame(width: 1, height: 5)
                SettingsBlockPicture(scene: scene, subject: .margins(margins), artwork: .landscape)
                line.frame(width: 1, height: 5)
                edge("Bottom")
            }
            .frame(maxWidth: 222)
            .layoutPriority(1)
            line.frame(height: 1)
            edge("Right")
        }
        .padding(.horizontal, 16)
    }

    private var line: some View {
        Color.primary.opacity(0.24)
    }

    @ViewBuilder private func edge(_ name: String) -> some View {
        if let edge = edges.first(where: { $0.name == name }) {
            SettingsNumberField(title: name, field: edge.field, context: scene.context, range: Self.range)
                .background(.background.opacity(0.6), in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.1)) }
                .settingsField(edge.field.mark)
                .lineLimit(1)
        }
    }
}
