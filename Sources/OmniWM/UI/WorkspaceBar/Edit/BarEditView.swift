// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarEditView: View {
    static let gap: CGFloat = 26
    static let margin: CGFloat = 56
    static let size = CGSize(width: 700, height: 560)
    private static let headerHeight: CGFloat = 64
    private static let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    let editor: BarEditor
    let edge: PopupAttachment.Edge
    let room: CGSize

    var body: some View {
        VStack(spacing: 0) {
            if edge == .above { undo }
            card
            if edge != .above { undo }
        }
        .padding(.top, edge == .left || edge == .right ? Self.margin : 0)
        .padding(.horizontal, Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .background { shortcuts }
        .task(id: editor.desktop.configuration.revision) { await editor.desktop.follow() }
    }

    private var card: some View {
        VStack(spacing: 0) {
            BarEditHeader(editor: editor).frame(height: Self.headerHeight)
            Divider().padding(.horizontal, 18)
            page.frame(height: pageHeight - Self.headerHeight - 1, alignment: .top)
                .disabled(editor.isSwitching || editor.desktop.isSwitching)
        }
        .frame(width: room.width, height: height, alignment: .top)
        .background { BarEditBackground() }
        .clipShape(Self.shape)
        .overlay { Self.shape.strokeBorder(.primary.opacity(0.16)).allowsHitTesting(false) }
        .background { shadow }
        .animation(.snappy(duration: 0.24), value: height)
        .modifier(SettingsFormulaSheet(settings: editor.desktop.settings, confirmation: editor.confirmation))
    }

    @ViewBuilder private var page: some View {
        switch editor.page {
        case .widgets:
            VStack(spacing: 0) {
                BarWidgetGallery(editor: editor)
                BarEditFooter(editor: editor)
            }
        case let .widget(name): BarWidgetPage(editor: editor, widget: name).id(name)
        case .styles: BarStylePage(editor: editor)
        }
    }

    private var height: CGFloat {
        editor.lift == nil ? pageHeight : Self.headerHeight
    }

    private var pageHeight: CGFloat {
        let wanted: CGFloat = switch editor.page {
        case .widgets: 510
        case .widget: max(editor.contentHeight, 60) + 212
        case .styles: 318
        }
        return min(wanted, room.height)
    }

    private var alignment: Alignment {
        switch edge {
        case .above: .bottom
        case .below: .top
        case .left: .trailing
        case .right: .leading
        }
    }

    private var undo: some View {
        SettingsUndoButton(undo: editor.undo)
            .disabled(editor.isSwitching)
            .padding(-6)
            .frame(width: room.width, height: Self.margin, alignment: .leading)
    }

    private var shadow: some View {
        Self.shape.fill(.black)
            .shadow(color: .black.opacity(0.4), radius: 22, y: 8)
            .mask {
                Rectangle().padding(-Self.margin)
                    .overlay { Self.shape.blendMode(.destinationOut) }
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }

    private var shortcuts: some View {
        ZStack {
            Button("Back") { withAnimation(.snappy) { editor.back() } }.keyboardShortcut(.cancelAction)
            Button("Undo") { withAnimation(.snappy) { editor.undo.undo() } }.keyboardShortcut("z")
        }
        .opacity(0)
        .allowsHitTesting(false)
    }
}

private struct BarEditBackground: NSViewRepresentable {
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    func makeNSView(context _: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context _: Context) {
        view.material = isOpaque ? .windowBackground : .hudWindow
        view.blendingMode = isOpaque ? .withinWindow : .behindWindow
    }
}

struct BarButtonStyle: ButtonStyle {
    var isProminent = false
    var isSelected = false
    var fills = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.medium)
            .foregroundStyle(isProminent ? .white : .primary)
            .lineLimit(1)
            .padding(.horizontal, isProminent ? 18 : 13)
            .fixedSize(horizontal: !fills, vertical: true)
            .frame(height: 34)
            .background(
                isProminent ? AnyShapeStyle(.tint) : isSelected ? AnyShapeStyle(.tint.opacity(0.24))
                    : AnyShapeStyle(.primary.opacity(0.09)),
                in: .capsule
            )
            .overlay { Capsule().strokeBorder(.primary.opacity(isProminent ? 0 : 0.1)) }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
    }
}

private struct BarEditHeader: View {
    let editor: BarEditor

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(SettingsTint.blue.color)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            if editor.lift != nil { EmptyView() } else if editor.trial == nil {
                tab("Add Widget", icon: "plus", page: .widgets)
                tab("Styles", icon: "paintpalette", page: .styles)
                more
                Button("Done") { editor.end() }.buttonStyle(BarButtonStyle(isProminent: true))
            } else if monitors.count > 1 { displays }
        }
        .padding(.horizontal, 18)
    }

    private var icon: String {
        editor.lift.map { editor.icon(of: $0.name) } ?? (editor.trial == nil ? "menubar.rectangle" : "eye")
    }

    private var title: String {
        if let lift = editor.lift { return editor.title(of: lift.name) }
        return editor.trial.map { "Previewing \(styleTitle($0))" } ?? "Edit Bar"
    }

    private var subtitle: String {
        if editor.lift != nil { return "Drop it on the bar where you want it. Escape puts it back." }
        let style = styleTitle(editor.style)
        if editor.trial != nil { return "Sample data · \(style) is still in use" }
        return switch editor.desktop.monitors.count {
        case 1: style
        case 2: "\(style) · Both displays"
        default: "\(style) · All displays"
        }
    }

    private func styleTitle(_ name: String) -> String {
        editor.desktop.configuration.styleTitle(name)
    }

    private func tab(_ title: String, icon: String, page: BarEditor.Page) -> some View {
        let isSelected = editor.page == page
        return Button { withAnimation(.snappy) { editor.show(page) } } label: {
            Label(title, systemImage: icon)
                .foregroundStyle(isSelected ? SettingsTint.blue.color : .primary)
        }
        .buttonStyle(BarButtonStyle(isSelected: isSelected))
    }

    private var more: some View {
        let desktop = editor.desktop
        return Menu {
            Button("Bar Settings…") {
                editor.end()
                desktop.controller.statusBarController?.openSettings(section: .styles)
            }
            Divider()
            Button("Put the Style’s Widgets Back") { editor.restoreStyleWidgets() }
                .disabled(desktop.layout?.customized != true)
        } label: {
            Image(systemName: "ellipsis").settingsHeaderButton()
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var monitors: [Monitor] {
        let bars = editor.desktop.controller.workspaceBarManager.barsByMonitor
        return editor.desktop.monitors.filter { bars[$0.id] != nil }
    }

    private var displays: some View {
        Menu {
            ForEach(monitors, id: \.id) { monitor in
                Button(monitor.name) { editor.begin(on: monitor.id, page: editor.page) }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "display")
                Text(monitors.first { $0.id == editor.monitor }?.name ?? "Display").lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .settingsHeaderButton()
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
