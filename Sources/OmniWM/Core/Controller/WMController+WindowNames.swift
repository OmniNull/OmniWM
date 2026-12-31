// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WMController {
    func windowName(of token: WindowToken) -> String {
        guard let entry = workspaceManager.entry(for: token) else { return "the other window" }
        let known = appInfoCache.presentation(for: entry, title: windowTitle(entry))
        if let title = known.title, !title.isEmpty { return title }
        return known.name ?? "the other window"
    }

    func windowIcon(of token: WindowToken) -> CGImage? {
        guard let entry = workspaceManager.entry(for: token),
              let icon = appInfoCache.presentation(for: entry).icon
        else { return nil }
        var frame = CGRect(origin: .zero, size: OverviewWindowFacts.iconPictureSize)
        return icon.cgImage(forProposedRect: &frame, context: nil, hints: nil)
    }
}
