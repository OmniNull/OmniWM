// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsAllView: View {
    let context: SettingsControlContext
    let apps: SettingsApps
    let monitors: [Monitor]
    let navigation: SettingsNavigationModel

    struct Row: Identifiable {
        let id: String
        let pages: [SettingsTopic.Page]

        init(_ title: String, _ topics: [SettingsTopic]) {
            id = title
            pages = topics.flatMap(\.pages)
        }
    }

    static let rows = [
        Row("Windows\u{00A0}& displays", [.windows, .border, .movement, .workspaces]),
        Row("Input\u{00A0}& apps", [.input, .apps]),
        Row("Tools", [.tools]),
        Row("Bar & OmniWM", [.bar, .app])
    ]

    var body: some View {
        SettingsTabPage(title: "All Settings") {
            Button { withAnimation(.snappy) { navigation.editPins() } } label: {
                Label("Pin a Setting…", systemImage: "pin").settingsHeaderButton()
            }
            .buttonStyle(.plain)
        } content: {
            VStack(spacing: 0) {
                ForEach(Self.rows) { row in buttons(in: row) }
            }
        }
        .frame(maxWidth: 1104, maxHeight: 780)
    }

    func buttons(in row: Row) -> some View {
        SettingsIconRow {
            Text(row.id)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.8))
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(row.pages) { page in
                Button { navigation.request(page.route) } label: {
                    SettingsIconLabel(page: page, index: self)
                }
                .buttonStyle(SettingsIconStyle())
            }
        }
        .overlay(alignment: .top) { Divider() }
    }

    func subtitle(for page: SettingsTopic.Page) -> String {
        let settings = context.settings
        switch page {
        case .windows: return gap
        case .border:
            let border = settings.borders
            guard border.enabled else { return "Off" }
            let style = border.gradient?.enabled == true ? "Gradient" : "One color"
            return "\(style) · \(border.width.formatted()) px"
        case .movement:
            let policy = context.controller.motionPolicy
            return policy.animationsEnabled ? policy.animationFeel.rawValue.capitalized : "Off"
        case .workspaces: return count(settings.workspaces.configurations.count, "workspace")
        case .displays: return count(monitors.count, "display")
        case .shortcuts:
            let assigned = settings.hotkeyBindings.count { !$0.binding.isUnassigned }
            return count(assigned + (context.controller.configScript?.acceptedBindings.count ?? 0), "shortcut")
        case .mouse: return "Focus & buttons"
        case .trackpad: return "Swipe gestures"
        case .rules:
            let rules = settings.appRules
            let total = rules.count + (context.controller.configScript?.acceptedRules.count ?? 0)
            if total == 1, let first = rules.first, first.hasBundleId {
                return "1 rule · \(apps.name(of: first))"
            }
            return count(total, "rule")
        case .colors: return "Colors & templates"
        case .overview: return settings.overview.enabled ? "All windows at once" : "Off"
        case .switcher: return settings.windowSwitcher.enabled ? "Keys & order" : "Off"
        case .palette: return "Find a command"
        case .launcher: return "Apps & commands"
        case .terminal: return settings.quakeTerminal.enabled ? "Shell & size" : "Off"
        case .styles:
            let configuration = context.controller.workspaceBarManager.shellConfiguration
            return configuration.styleTitle(configuration.config.profile)
        case .menuBar: return "Icon & menu items"
        case .general: return "Login & settings file"
        case .permissions: return "Access & network"
        case .troubleshooting:
            let issues = context.controller.diagnosticsIssues.count
            guard issues > 0 else { return "Record a problem" }
            return issues == 1 ? "1 thing needs attention" : "\(issues) things need attention"
        }
    }

    private func count(_ number: Int, _ noun: String) -> String {
        number == 1 ? "1 \(noun)" : "\(number) \(noun)s"
    }

    private var gap: String {
        let settings = context.settings
        let splits = settings.workspaces.usualLayout == .dwindle
        func size(on monitor: Monitor) -> CGFloat {
            splits ? settings.dwindle.resolved(for: monitor).innerGap : settings.gaps.resolved(for: monitor).innerGap
        }
        let value = monitors.first.map(size) ?? settings.gaps.resolvedInnerGap(nil)
        if monitors.dropFirst().contains(where: { size(on: $0) != value }) {
            return "\(settings.gaps.size.formatted()) px default gap"
        }
        return "\(value.formatted()) px gap"
    }
}

struct SettingsIconLabel: View {
    let page: SettingsTopic.Page
    let index: SettingsAllView

    var title: Text {
        Text(page.title).font(.system(size: 15.5, weight: .semibold)).tracking(-0.2)
    }

    var body: some View {
        let warning = page == .troubleshooting && !index.context.controller.diagnosticsIssues.isEmpty
        let detail = index.subtitle(for: page)
        VStack(spacing: 4) {
            SettingsPageIcon(page: page)
                .equatable()
                .frame(width: 66, height: 66)
                .padding(.bottom, 7)
            title.lineLimit(1)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(warning ? SettingsTint.orange.color : .secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .minimumScaleFactor(0.9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .help(detail)
    }
}

private struct SettingsIconStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if hovering || configuration.isPressed {
                    let shape = RoundedRectangle(cornerRadius: 18)
                    shape.fill(.primary.opacity(configuration.isPressed ? 0.12 : 0.065))
                        .overlay { shape.strokeBorder(.primary.opacity(0.1)) }
                }
            }
            .onHover { hovering = $0 }
    }
}

struct SettingsIconRow: Layout {
    static let height: CGFloat = 166
    static let idealWidth: CGFloat = 1056

    struct Frames {
        let width: CGFloat
        let count: Int

        var compact: Bool {
            width < 900
        }

        var title: CGRect {
            if compact { return CGRect(x: 6, y: 8, width: width - 12, height: 24) }
            return CGRect(x: 8, y: 0, width: 102, height: height)
        }

        func button(at index: Int) -> CGRect {
            let start: CGFloat = compact ? 0 : 132
            let column = (width - start) / CGFloat(count)
            return CGRect(x: start + CGFloat(index) * column, y: 0, width: column, height: height)
                .insetBy(dx: compact ? 2 : 8, dy: compact ? 0 : 10)
                .divided(atDistance: compact ? 34 : 0, from: .minYEdge).remainder
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Self.idealWidth
        return CGSize(width: width.isFinite ? width : Self.idealWidth, height: Self.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = Frames(width: bounds.width, count: subviews.count - 1)
        for (index, view) in subviews.enumerated() {
            let frame = index == 0 ? frames.title : frames.button(at: index - 1)
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.midY),
                anchor: .leading, proposal: ProposedViewSize(frame.size)
            )
        }
    }
}
