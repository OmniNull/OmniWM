// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct FillLeftOfNotchWidthRows: View {
    @Binding var width: WorkspaceBarFillWidth
    let automaticWidth: Double
    @State private var draft: Double?

    var body: some View {
        Picker("Fill Width", selection: Binding(
            get: { width.points == nil ? Choice.automatic : Choice.custom },
            set: { choice in
                if choice == .automatic { width = .auto } else { write(width.points ?? automaticWidth) }
            }
        )) {
            Text("Automatic").tag(Choice.automatic)
            Text("Custom").tag(Choice.custom)
        }
        .help("Automatic fills up to the notch, or half the menu bar without one")
        .onChange(of: width) { draft = nil }
        if let points = width.points {
            LabeledContent("Width") {
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 8) {
                        Stepper("Width", value: Binding(get: { points }, set: stepped(to:)), step: 10)
                            .labelsHidden()
                        TextField(
                            "Width",
                            value: Binding(get: { draft ?? points }, set: { draft = $0 }),
                            format: .number
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 64)
                        .multilineTextAlignment(.trailing)
                        .onSubmit(commit)
                        SettingsValueText(text: width.displayName, width: 60)
                    }
                    if let draft, draft != points {
                        HStack {
                            Button("Cancel") { self.draft = nil }
                            Button("Apply", action: commit)
                        }
                    }
                }
            }
        }
    }

    private func stepped(to value: Double) {
        draft = nil
        write(value)
    }

    private func commit() {
        if let draft { write(draft) }
        draft = nil
    }

    private func write(_ value: Double) {
        guard let next = WorkspaceBarFillWidth(width: max(value, Double(WorkspaceBarGeometry.minimumIslandWidth))),
              next != width
        else { return }
        width = next
    }

    private enum Choice: Hashable {
        case automatic
        case custom
    }
}
