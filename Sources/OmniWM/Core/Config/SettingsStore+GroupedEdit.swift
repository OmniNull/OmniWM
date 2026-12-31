// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension SettingsStore {
    func edit(_ change: () -> Void) {
        guard hasGroupedEdit == nil else { return change() }
        pauseSaving()
        change()
        resumeSaving()
    }

    func pauseSaving() {
        if hasGroupedEdit == nil { hasGroupedEdit = false }
    }

    func resumeSaving() {
        let needsSaving = hasGroupedEdit == true
        hasGroupedEdit = nil
        if needsSaving { scheduleSave() }
    }
}
