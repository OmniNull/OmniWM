// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsToolPicture: View {
    let tool: SettingsTool
    let settings: SettingsStore
    @Environment(\.colorScheme) private var colorScheme

    private static let drawnWidth: CGFloat = 384

    var body: some View {
        GeometryReader { geometry in
            let scale = max(0.01, geometry.size.width / Self.drawnWidth)
            picture
                .frame(width: Self.drawnWidth, height: geometry.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
        .accessibilityHidden(true)
    }

    private var picture: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        return ZStack {
            Canvas { context, size in
                context.drawBackdrop(ready ? .dusk : nil, in: CGRect(origin: .zero, size: size), radius: 0)
                if tool != .overview {
                    let gap = size.width * 0.04
                    let width = (size.width - 3 * gap) / 2
                    for (index, artwork) in [SettingsDisplayPicture.Artwork.editor, .reader].enumerated() {
                        context.drawWindow(CGRect(
                            x: gap + CGFloat(index) * (width + gap), y: gap, width: width, height: size.height - 2 * gap
                        ), radius: 9, artwork: artwork, ready: ready)
                    }
                }
            }
            switch tool {
            case .overview: overview(ready)
            case .switcher: switcher(ready)
            case .palette: palette
            case .terminal: terminal
            }
        }
    }

    private func overview(_ ready: Bool) -> some View {
        let overview = settings.overview
        let selected = overview.matchFocusBorder
            ? BorderConfig.from(settings: settings, isDark: colorScheme == .dark).color : overview.selectedBorderColor
        return Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(overview.backdropColor.swiftUIColor))
            let zoom = overview.zoom
            let width = size.width * 0.25 * zoom
            let height = width * 0.68
            for row in 0 ..< 3 {
                for column in 0 ..< 3 {
                    let frame = CGRect(
                        x: size.width / 2 + (CGFloat(column) - 1.5) * width * 1.12 + width * 0.06,
                        y: size.height / 2 + (CGFloat(row) - 1.5) * height * 1.2 + height * 0.1,
                        width: width, height: height
                    )
                    let index = row * 3 + column
                    let color = index == 4 ? selected : index == 5
                        ? overview.hoveredBorderColor : overview.normalBorderColor
                    context.drawWindow(
                        frame, radius: 5, artwork: [.editor, .reader, .landscape][(row + column) % 3], ready: ready
                    )
                    context.stroke(
                        Path(roundedRect: frame.insetBy(dx: -1, dy: -1), cornerRadius: 6),
                        with: .color(color.swiftUIColor),
                        lineWidth: index == 4 ? 3 : 1.5
                    )
                }
            }
        }
    }

    private func switcher(_ ready: Bool) -> some View {
        VStack(spacing: 8) {
            Canvas { context, size in
                let width = (size.width - 3 * 10) / 4
                for index in 0 ..< 4 {
                    let frame = CGRect(x: CGFloat(index) * (width + 10), y: 0, width: width, height: size.height)
                        .insetBy(dx: 4, dy: 4)
                    if index == 1 {
                        context.stroke(
                            Path(roundedRect: frame.insetBy(dx: -3, dy: -3), cornerRadius: 9), with: .color(.white),
                            lineWidth: 2
                        )
                    }
                    context.drawWindow(
                        frame, radius: 7, artwork: [.editor, .reader, .landscape, .editor][index], ready: ready
                    )
                }
            }
            .frame(width: 260, height: 62)
            if settings.windowSwitcher.showFooter {
                Text("4 windows").font(.system(size: 9)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(12)
        .background(.black.opacity(0.8), in: .rect(cornerRadius: 16))
    }

    private var palette: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("cal", systemImage: "magnifyingglass").font(.system(size: 15))
            Divider().overlay(.white.opacity(0.3))
            Label("Calculator", systemImage: "app")
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.18), in: .rect(cornerRadius: 6))
            Label("Calendar", systemImage: "app").padding(.horizontal, 6)
            if settings.commandPalette.unifiedSearch {
                Label("Center Column", systemImage: "command").padding(.horizontal, 6)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.white)
        .padding(12)
        .frame(width: 210)
        .background(.black.opacity(0.88), in: .rect(cornerRadius: 14))
    }

    private var terminal: some View {
        GeometryReader { geometry in
            let quake = settings.quakeTerminal
            let size = CGSize(
                width: geometry.size.width * quake.widthPercent / 100,
                height: geometry.size.height * quake.heightPercent / 100
            )
            let alignment: Alignment = switch quake.position {
            case .top: .top
            case .bottom: .bottom
            case .left: .leading
            case .right: .trailing
            case .center: .center
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("~ omniwmctl query windows")
                Text("12 windows on 9 workspaces").foregroundStyle(.white.opacity(0.6))
                Text("~ ▌")
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.white)
            .padding(10)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(.black.opacity(max(0.35, quake.opacity)), in: .rect(cornerRadius: 8))
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        }
    }
}
