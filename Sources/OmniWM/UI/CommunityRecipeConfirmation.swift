// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityRecipeConfirmation: View {
    let confirmation: CommunityCatalog.RecipeConfirmation
    let finish: (Bool) -> Void

    var body: some View {
        let preview = confirmation.prepared.preview
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(confirmation.listing.subtitle).font(.caption).foregroundStyle(.secondary)
            if !confirmation.listing.isOfficial {
                Text("Not reviewed: nobody at OmniWM checked this package.")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    section("Shortcuts", preview.shortcuts)
                    section("Modes", preview.modes.map { "\($0.name): \($0.keys.joined(separator: ", "))" })
                    if preview.ruleCount > 0 {
                        section("Window rules", [
                            "\(preview.ruleCount) rule\(preview.ruleCount == 1 ? "" : "s")"
                                +
                                (preview.ruleBundles
                                    .isEmpty ? "" : " for \(preview.ruleBundles.joined(separator: ", "))")
                        ])
                    }
                    if preview.focusPolicyCount > 0 {
                        section("Focus policies", ["\(preview.focusPolicyCount)"])
                    }
                    if preview.placementCount > 0 {
                        section("Placements", ["\(preview.placementCount)"])
                    }
                    section("Commands", preview.commands)
                    section("Events", preview.events.map(\.rawValue))
                    if preview.timerCount > 0 {
                        section("Timers", ["\(preview.timerCount)"])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 260)
            Text("Its callbacks can change windows, run OmniWM actions and launch programs.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { finish(false) }.keyboardShortcut(.cancelAction)
                Button(action) { finish(true) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private var title: String {
        switch confirmation.action {
        case .turnOn: "Turn on \(confirmation.listing.title)?"
        case .update: "Update \(confirmation.listing.title) to \(confirmation.prepared.recipe.version)?"
        }
    }

    private var action: String {
        switch confirmation.action {
        case .turnOn: "Turn On"
        case .update: "Update"
        }
    }

    @ViewBuilder
    private func section(_ heading: String, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(heading).font(.callout)
                ForEach(lines, id: \.self) { Text("• \($0)").foregroundStyle(.secondary) }
            }
        }
    }
}
