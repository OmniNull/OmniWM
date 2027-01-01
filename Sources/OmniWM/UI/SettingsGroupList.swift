// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsGroup: Hashable, Identifiable {
    let title: String
    let icon: String
    let tint: SettingsTint
    var toggle: SettingsControlKey?
    var keys: [SettingsControlKey] = []
    var otherAnchors: [String] = []
    var isFolded = false
    var isTrailing = false

    var id: String {
        title
    }

    func adding(anchors: [String]) -> Self {
        var group = self
        group.otherAnchors += anchors
        return group
    }

    var controls: [SettingsControlKey] {
        [toggle].compactMap(\.self) + keys
    }

    var anchors: [String] {
        controls.flatMap(\.info.anchors) + otherAnchors
    }
}

struct SettingsPageFrame<Pane: View, List: View>: View {
    private static var spacing: CGFloat {
        18
    }

    @ViewBuilder let pane: (CGFloat) -> Pane
    @ViewBuilder let list: List

    var body: some View {
        GeometryReader { geometry in
            let width = SettingsPageMetrics.paneWidth(in: geometry.size.width, spacing: Self.spacing)
            HStack(alignment: .top, spacing: Self.spacing) {
                pane(width - 2 * SettingsPanel.padding)
                    .environment(\.settingsStacksRows, width < SettingsPageMetrics.stackedWidth)
                    .padding(SettingsPanel.padding)
                    .frame(width: width)
                    .settingsPanel(cornerRadius: 24)
                list
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

enum SettingsPageMetrics {
    private static let listWidth: CGFloat = 560
    private static let paneWidths: ClosedRange<CGFloat> = 230 ... 420
    static let stackedWidth: CGFloat = 340
    static let twoColumns: CGFloat = 820

    static func paneWidth(in width: CGFloat, spacing: CGFloat) -> CGFloat {
        min(paneWidths.upperBound, max(paneWidths.lowerBound, width - spacing - listWidth))
    }
}

struct SettingsGroupList<Lead: View, Extra: View, After: View>: View {
    private struct Goal: Equatable {
        let visit: Int
        let group: String?
    }

    private struct Found: Equatable {
        let control: String
        let visit: Int
    }

    let groups: [SettingsGroup]
    let context: SettingsControlContext
    @Bindable var navigation: SettingsNavigationModel
    var onShow: (SettingsGroup) -> Void = { _ in }
    @ViewBuilder let lead: (SettingsGroup) -> Lead
    @ViewBuilder let extra: (SettingsGroup) -> Extra
    @ViewBuilder let after: (SettingsGroup) -> After
    @State private var opened: Set<SettingsGroup.ID> = []
    @State private var found: Found?

    var body: some View {
        let anchor = navigation.route.anchor
        let target = anchor.flatMap { anchor in groups.first { $0.anchors.contains(anchor) } }
        GeometryReader { geometry in
            let isWide = geometry.size.width > SettingsPageMetrics.twoColumns && groups.contains(where: \.isTrailing)
            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: 18) {
                        stack(isWide ? groups.filter { !$0.isTrailing } : groups)
                        if isWide { stack(groups.filter(\.isTrailing)) }
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.never)
                .scrollEdgeEffectStyle(.soft, for: .all)
                .onChange(of: Goal(visit: navigation.visit, group: target?.id), initial: true) { _, goal in
                    guard let anchor, let target else { return }
                    if target.isFolded { opened.insert(target.id) }
                    onShow(target)
                    proxy.scrollTo(target.id, anchor: .top)
                    let control = target.controls.first { $0.info.anchors.contains(anchor) }?.rawValue ?? anchor
                    found = Found(control: control, visit: goal.visit)
                }
                .onChange(of: found, initial: true) { _, found in
                    if let found { proxy.scrollTo(found.control, anchor: .center) }
                }
            }
        }
        .environment(\.settingsFoundAnchor, anchor)
        .environment(\.settingsFoundVisit, found.map { [$0.control: $0.visit] } ?? [:])
    }

    private func stack(_ groups: [SettingsGroup]) -> some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(groups) { group in
                card(group)
                after(group)
            }
        }
    }

    private func isOn(_ group: SettingsGroup) -> Bool {
        guard let key = group.toggle, case let .toggle(field) = context.control(key).value(of: key) else {
            return true
        }
        return field.value
    }

    private func card(_ group: SettingsGroup) -> some View {
        let isOpen = !group.isFolded || opened.contains(group.id)
        return VStack(alignment: .leading, spacing: 10) {
            if group.isFolded {
                Button {
                    withAnimation(.snappy) { if isOpen { opened.remove(group.id) } else { opened.insert(group.id) } }
                } label: {
                    HStack {
                        SettingsCardTitle(title: group.title, icon: group.icon, tint: group.tint)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else if let key = group.toggle, case let .toggle(field) = context.control(key).value(of: key) {
                HStack {
                    SettingsCardTitle(title: group.title, icon: group.icon, tint: group.tint)
                    Spacer()
                    SettingsSwitchControl(title: group.title, field: field, context: context.control(key))
                        .disabled(!field.isAvailable || !context.isActive(key))
                }
                .settingsField(field.mark)
                .modifier(SettingsControlFrame(key: key, context: context))
            } else {
                SettingsCardTitle(title: group.title, icon: group.icon, tint: group.tint)
            }
            if isOpen, isOn(group) {
                lead(group)
                ForEach(group.keys.filter(context.isRelevant), id: \.self) { key in
                    SettingsControlView(key: key, context: context)
                        .modifier(SettingsControlFrame(key: key, context: context))
                }
                extra(group)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsPanel(cornerRadius: 20, tint: group.tint)
        .onHover { if $0 { onShow(group) } }
        .id(group.id)
    }
}

extension SettingsGroupList where Lead == EmptyView {
    init(
        groups: [SettingsGroup],
        context: SettingsControlContext,
        navigation: SettingsNavigationModel,
        onShow: @escaping (SettingsGroup) -> Void = { _ in },
        @ViewBuilder extra: @escaping (SettingsGroup) -> Extra,
        @ViewBuilder after: @escaping (SettingsGroup) -> After
    ) {
        self.init(
            groups: groups, context: context, navigation: navigation, onShow: onShow, lead: { _ in EmptyView() },
            extra: extra, after: after
        )
    }
}

extension EnvironmentValues {
    @Entry var settingsFoundVisit: [String: Int] = [:]
}

private struct SettingsControlFrame: ViewModifier {
    let key: SettingsControlKey
    let context: SettingsControlContext

    func body(content: Content) -> some View {
        content
            .modifier(SettingsFoundMark(id: key.rawValue))
            .modifier(SettingsPinnable(
                block: key.canPin(on: context.target) ? SettingsBlock(for: key) : nil,
                display: key.display(context.target)
            ))
            .id(key.rawValue)
    }
}

extension View {
    @ViewBuilder
    func settingsAnchor(_ id: String?) -> some View {
        if let id { modifier(SettingsFoundMark(id: id)).id(id) } else { self }
    }
}

struct SettingsFoundMark: ViewModifier {
    let id: String
    @Environment(\.settingsFoundVisit) private var visits

    func body(content: Content) -> some View {
        let visit = visits[id]
        content.background {
            RoundedRectangle(cornerRadius: 10)
                .fill(.tint)
                .padding(-7)
                .phaseAnimator([0, 0.28, 0], trigger: visit) { mark, strength in
                    mark.opacity(visit == nil ? 0 : strength)
                } animation: { _ in .easeInOut(duration: 0.7) }
        }
    }
}
