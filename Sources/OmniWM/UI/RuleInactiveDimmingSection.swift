// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct RuleInactiveDimmingSection: View {
    @Binding var draft: AppRuleDraft
    var row: String?

    var body: some View {
        Section("Dim Inactive Windows") {
            Toggle("Keep Matching Windows Bright", isOn: $draft.exemptFromInactiveDimming)
                .settingsField(.appRules, row: row, leaf: "exemptFromInactiveDimming")
            SettingsCaption("Matching windows keep their full brightness while Dim Inactive Windows is on.")
        }
    }
}
