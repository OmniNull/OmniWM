// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct HotkeyConflictAlerts: ViewModifier {
    @Binding var conflictAlert: ConflictAlert?
    @Binding var captureRejection: String?
    let settings: SettingsStore
    let onReplaced: () -> Void
    let onCancelled: () -> Void

    func body(content: Content) -> some View {
        content
            .alert(
                "Hotkey Conflict",
                isPresented: Binding(get: { conflictAlert != nil }, set: { if !$0 { conflictAlert = nil } }),
                presenting: conflictAlert
            ) { alert in
                Button("Replace", role: .destructive) {
                    HotkeyBindingEditor.applyConflictResolution(alert, settings: settings)
                    onReplaced()
                }
                Button("Cancel", role: .cancel) {
                    onCancelled()
                }
            } message: { alert in
                Text(alert.message)
            }
            .alert(
                "Hotkey Conflict",
                isPresented: Binding(get: { captureRejection != nil }, set: { if !$0 { captureRejection = nil } }),
                presenting: captureRejection
            ) { _ in
                Button("OK", role: .cancel) {}
                    .id("OK")
            } message: { message in
                Text(message)
            }
    }
}
