// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsBorderBlock: View {
    let scene: SettingsBlockScene
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let context = scene.context
        let field = context.border
        VStack(alignment: .leading, spacing: 12) {
            SettingsBlockHeader(scene: scene) {
                SettingsSwitchControl(title: scene.title, field: context.borderOn, context: context)
            }
            if scene.isWide {
                HStack(spacing: 20) {
                    picture
                    VStack(spacing: 24) {
                        HStack {
                            style(field, context)
                            width(field, context)
                        }
                        SettingsBorderColors(context: context, field: field, height: 30)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                picture
                SettingsBorderColors(context: context, field: field)
            }
        }
        .settingsField(field.mark)
    }

    private var picture: some View {
        SettingsBorderPicture(border: .from(settings: scene.context.settings, isDark: colorScheme == .dark))
            .clipShape(.rect(cornerRadius: 12))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func style(_ field: SettingsField<SettingsBorderLook>, _ context: SettingsControlContext) -> some View {
        Menu {
            Button("One color") { choose(field, context) { $0.chooseGradient(false) } }
            Button("Gradient") { choose(field, context) { $0.chooseGradient(true) } }
        } label: {
            SettingsMenuLabel(text: field.value.hasGradient ? "Gradient" : "One color", fills: true)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    private func width(_ field: SettingsField<SettingsBorderLook>, _ context: SettingsControlContext) -> some View {
        Menu {
            ForEach(1 ... 12, id: \.self) { width in
                Button("\(width) px") { choose(field, context) { $0.width = Double(width) } }
            }
        } label: {
            SettingsMenuLabel(text: "\(field.value.width.formatted()) px")
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func choose(
        _ field: SettingsField<SettingsBorderLook>,
        _ context: SettingsControlContext,
        _ edit: (inout SettingsBorderLook) -> Void
    ) {
        var look = field.read()
        edit(&look)
        withAnimation(.snappy) { context.choose(look, in: field) }
    }
}

struct SettingsBorderColors: View {
    static let colors = [
        SettingsStore.defaultExport.borders.color, SettingsColor(red: 0, green: 0.48, blue: 1, alpha: 1),
        SettingsColor(red: 0.69, green: 0.32, blue: 0.87, alpha: 1),
        SettingsColor(red: 1, green: 0.18, blue: 0.33, alpha: 1),
        SettingsColor(red: 1, green: 0.58, blue: 0, alpha: 1), SettingsColor(red: 1, green: 0.8, blue: 0, alpha: 1),
        SettingsColor(red: 0.2, green: 0.78, blue: 0.35, alpha: 1)
    ]

    let context: SettingsControlContext
    let field: SettingsField<SettingsBorderLook>
    var height: CGFloat = 24
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        if field.value.hasGradient {
            SettingsGradientBar(look: field.value, isDark: isDark)
                .overlay { SettingsGradientEditor(
                    context: context.withUndoName("Gradient"),
                    field: field,
                    isDark: isDark
                ) }
                .frame(height: height)
                .help("Click an end to choose its color")
        } else {
            palette(field, isDark: isDark)
        }
    }

    private func palette(_ field: SettingsField<SettingsBorderLook>, isDark: Bool) -> some View {
        let shown = isDark ? field.value.darkColor ?? field.value.color : field.value.color
        let colors = Self.colors.contains(shown) ? Self.colors : [shown] + Self.colors.dropLast()
        return HStack(spacing: 0) {
            ForEach(colors.indices, id: \.self) { index in
                let color = colors[index]
                if index > 0 { Spacer(minLength: 0) }
                let isSelected = field.value.enabled && color == shown
                Button {
                    var look = field.read()
                    look.choose(color, isDark: isDark)
                    context.withUndoName("Color").choose(look, in: field)
                } label: {
                    Circle()
                        .fill(color.swiftUIColor)
                        .frame(width: 20, height: 20)
                        .overlay { Circle().strokeBorder(.primary, lineWidth: isSelected ? 2 : 0).padding(-3) }
                        .padding(3)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct SettingsGradientBar: View {
    let look: SettingsBorderLook
    let isDark: Bool

    var body: some View {
        let colors = look.ends(isDark: isDark)
        Capsule()
            .fill(LinearGradient(
                colors: [colors.start.swiftUIColor, colors.end.swiftUIColor], startPoint: .leading, endPoint: .trailing
            ))
            .overlay {
                HStack(spacing: 0) {
                    handle(colors.start)
                    Spacer()
                    handle(colors.end)
                }
            }
    }

    private func handle(_ color: SettingsColor) -> some View {
        Circle()
            .fill(color.swiftUIColor)
            .overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
            .shadow(color: .black.opacity(0.16), radius: 1, y: 1)
            .aspectRatio(1, contentMode: .fit)
    }
}

struct SettingsGradientEditor: NSViewRepresentable {
    let context: SettingsControlContext
    let field: SettingsField<SettingsBorderLook>
    let isDark: Bool

    func makeNSView(context _: Context) -> Track {
        Track(frame: .zero)
    }

    func updateNSView(_ view: Track, context _: Context) {
        view.editor = self
    }

    static func dismantleNSView(_ view: Track, coordinator _: ()) {
        view.finish()
        view.editor = nil
    }

    private func choose(_ color: SettingsColor, start: Bool) {
        let current = field.read()
        var next = current
        next.setEnds(start: start ? color : nil, end: start ? nil : color, isDark: isDark)
        if next != current {
            let key = isDark ? (start ? "dark start" : "dark end") : (start ? "light start" : "light end")
            context.change(field, merging: key) { field.write(next) }
        }
    }

    final class Track: NSView {
        var editor: SettingsGradientEditor?
        private var well: NSColorWell?
        private var start = false

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .pointingHand)
        }

        override func mouseDown(with event: NSEvent) {
            guard let editor else { return }
            finish()
            start = convert(event.locationInWindow, from: nil).x < bounds.midX
            let ends = editor.field.read().ends(isDark: editor.isDark)
            let picker = NSColorWell()
            picker.supportsAlpha = true
            picker.color = NSColor((start ? ends.start : ends.end).swiftUIColor)
            picker.target = self
            picker.action = #selector(picked)
            well = picker
            picker.activate(true)
            if !NSColorPanel.shared.isVisible { NSColorPanel.shared.orderFront(nil) }
        }

        func finish() {
            well?.deactivate()
            well = nil
        }

        @objc private func picked(_ sender: NSColorWell) {
            if let color = SettingsColor(nsColor: sender.color) { editor?.choose(color, start: start) }
        }
    }
}
