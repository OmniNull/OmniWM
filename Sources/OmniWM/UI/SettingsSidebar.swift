// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsSidebar: View {
    @Bindable var navigation: SettingsNavigationModel
    var diagnosticsIssueCount = 0

    var body: some View {
        List(selection: Binding(
            get: { navigation.section.sidebarSection },
            set: { navigation.selectSidebarSection($0) }
        )) {
            ForEach(SettingsSectionGroup.allCases) { group in
                if let title = group.displayName {
                    Section(title) { rows(group) }
                } else {
                    rows(group)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func rows(_ group: SettingsSectionGroup) -> some View {
        ForEach(group.sections) { section in
            Label(section.sidebarTitle, systemImage: section.sidebarIcon)
                .badge(badge(for: section))
                .tag(section)
        }
    }

    private func badge(for section: SettingsSection) -> Text? {
        guard section == .diagnostics, diagnosticsIssueCount > 0 else { return nil }
        return Text(diagnosticsIssueCount.formatted())
    }
}
