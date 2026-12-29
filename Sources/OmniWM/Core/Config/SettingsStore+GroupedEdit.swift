// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension SettingsStore {
    func edit(_ change: () -> Void) {
        guard hasGroupedEdit == nil else { return change() }
        hasGroupedEdit = false
        change()
        let needsSaving = hasGroupedEdit == true
        hasGroupedEdit = nil
        if needsSaving { scheduleSave() }
    }
}
