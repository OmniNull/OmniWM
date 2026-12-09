// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellPermissionDecisions {
    mutating func removeNetworkAllows(_ delta: ShellNetworkHostDelta) {
        let removed = Dictionary(
            uniqueKeysWithValues: delta.changes
                .filter { !$0.removed.isEmpty }
                .map { ($0.principal, Set($0.removed)) }
        )
        guard !removed.isEmpty else { return }
        for index in widgets.indices {
            guard let hosts = removed[widgets[index].principal] else { continue }
            widgets[index].allowed.removeAll { hosts.contains(ShellHTTPPolicy.canonicalHost($0)) }
        }
        widgets.removeAll { widget in
            widget.allowed.isEmpty && widget.denied.isEmpty && removed[widget.principal] != nil
        }
    }
}
