// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellPermissionDecisions {
    mutating func removeNetworkAllows(_ delta: ShellNetworkHostDelta) {
        let changed = Dictionary(
            uniqueKeysWithValues: delta.changes
                .map { ($0.principal, Set($0.added).union($0.removed)) }
        )
        guard !changed.isEmpty else { return }
        for index in widgets.indices {
            guard let hosts = changed[widgets[index].principal] else { continue }
            widgets[index].allowed.removeAll { hosts.contains(ShellHTTPPolicy.canonicalHost($0)) }
        }
        widgets.removeAll { widget in
            widget.allowed.isEmpty && widget.denied.isEmpty && changed[widget.principal] != nil
        }
    }
}

extension SettingsStore {
    func commitPackageNetworkDecisions(_ delta: ShellNetworkHostDelta) throws {
        guard !delta.changes.isEmpty else { return }
        var draft = toExport()
        draft.shellPermissions.removeNetworkAllows(delta)
        try commitSettingsDraft(draft, verifyUnchanged: true)
    }
}
