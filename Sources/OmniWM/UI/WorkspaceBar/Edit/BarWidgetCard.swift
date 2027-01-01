// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarWidgetCard: View {
    let editor: BarEditor
    let widget: String
    @State private var picture: ShellSettingsPreviewRaster.Image?

    private var image: NSImage? {
        picture.map { NSImage(cgImage: $0.image, size: $0.size) }
            ?? NSImage(systemSymbolName: editor.icon(of: widget), accessibilityDescription: nil)
    }

    var body: some View {
        let desktop = editor.desktop
        let isPlaced = editor.order.place(of: widget) != nil
        BarCard(
            title: desktop.displayTitle(for: widget),
            icon: editor.icon(of: widget), tint: SettingsTint(for: widget), isPlaced: isPlaced,
            help: isPlaced ? "On the bar. Click to change it" : ShellWidgetSettingsModel.description(widget),
            action: {
                withAnimation(.snappy) {
                    if isPlaced { editor.show(.widget(widget)) }
                    else { editor.add(widget, picture: image) }
                }
            },
            lift: {
                guard !isPlaced, let image else { return }
                editor.liftOut(widget, image, image.size, NSEvent.mouseLocation)
            },
            picture: { BarWidgetPicture(desktop: desktop, widget: widget, icon: editor.icon(of: widget), $picture) }
        )
    }
}

struct BarItemCard: View {
    private static let iconSize = CGSize(width: 22, height: 22)

    let editor: BarEditor
    let item: DiscoveredStatusItem
    let icon: NSImage?

    private var sample: NSImage? {
        guard let copy = icon?.copy() as? NSImage else { return nil }
        copy.size = Self.iconSize
        return copy
    }

    var body: some View {
        BarCard(
            title: item.title(numbered: true),
            icon: "menubar.arrow.up.rectangle", tint: .blue, isPlaced: false, help: item.title,
            action: { withAnimation(.snappy) { editor.add(editor.slot(for: item), picture: sample) } },
            lift: {
                guard let sample else { return }
                editor.liftOut(editor.slot(for: item), sample, Self.iconSize, NSEvent.mouseLocation)
            },
            picture: {
                HStack(spacing: 7) {
                    if let icon {
                        Image(nsImage: icon).resizable()
                            .frame(width: Self.iconSize.width, height: Self.iconSize.height)
                    }
                    if !item.title.isEmpty { Text(item.title).lineLimit(1) }
                }
            }
        )
    }
}

private struct BarCard<Picture: View>: View {
    let title: String
    let icon: String
    let tint: SettingsTint
    let isPlaced: Bool
    let help: String
    let action: () -> Void
    let lift: () -> Void
    @ViewBuilder let picture: Picture
    @GestureState private var isLifted = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(tint.color)
                        .frame(width: 18)
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                picture.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(12)
            .frame(height: 96)
            .settingsPanel(cornerRadius: 16, tint: tint)
            .overlay(alignment: .topTrailing) {
                Image(systemName: isPlaced ? "checkmark" : "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(isPlaced ? AnyShapeStyle(.gray) : AnyShapeStyle(.tint), in: .circle)
                    .offset(x: 8, y: -8)
            }
            .contentShape(BarCardShape())
        }
        .buttonStyle(.plain)
        .help(help)
        .highPriorityGesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .updating($isLifted) { _, state, _ in state = true }
        )
        .onChange(of: isLifted) { if isLifted { lift() } }
    }
}

private struct BarCardShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: 16)
        path.addEllipse(in: CGRect(x: rect.maxX - 14, y: rect.minY - 8, width: 22, height: 22))
        return path
    }
}

struct BarWidgetPicture: View {
    private struct Key: Equatable {
        let config: ShellConfig?
        let isDark: Bool
        let generation: UInt64
    }

    let desktop: ShellDesktopEditor
    let widget: String
    let icon: String
    @Binding var picture: ShellSettingsPreviewRaster.Image?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var isMissing = false

    init(
        desktop: ShellDesktopEditor, widget: String, icon: String,
        _ picture: Binding<ShellSettingsPreviewRaster.Image?>
    ) {
        self.desktop = desktop
        self.widget = widget
        self.icon = icon
        _picture = picture
    }

    var body: some View {
        ZStack {
            if let picture {
                Image(decorative: picture.image, scale: displayScale).resizable()
                    .aspectRatio(picture.size.width / max(1, picture.size.height), contentMode: .fit)
                    .frame(maxWidth: picture.size.width, maxHeight: picture.size.height)
            } else if isMissing {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(.tertiary)
                    .help("Appears on the bar when it has something to show")
            }
        }
        .task(id: Key(
            config: desktop.snapshot?.config, isDark: colorScheme == .dark,
            generation: desktop.configuration.sourceGeneration
        )) {
            guard let config = desktop.snapshot?.config, let style = desktop.previewStyle else { return }
            let drawn = try? await ShellSettingsPreview.widgetImage(widget, popout: false, request: .init(
                config: config, surface: .bar, style: style, scale: displayScale, dark: colorScheme == .dark,
                fullWidth: false, sourceGeneration: desktop.configuration.sourceGeneration
            ))
            guard !Task.isCancelled else { return }
            picture = drawn?.picture
            isMissing = picture == nil
        }
    }
}

extension SettingsTint {
    init(for widget: String) {
        self = switch ShellSlotID.base(widget) {
        case "clock",
             "world-clock",
             "workspaces",
             "wifi",
             "wifi-networks": .blue
        case "calendar",
             "privacy": .coral
        case "weather",
             "battery",
             "battery-details": .yellow
        case "stats",
             "system-stats",
             "launcher": .mint
        case "media",
             "bluetooth",
             "scratchpads": .purple
        case "volume",
             "control-center": .pink
        default: .orange
        }
    }
}
