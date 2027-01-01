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

    func settledFrame(of token: WindowToken) -> CGRect? {
        guard let workspaceId = workspaceManager.workspace(for: token) else { return nil }
        if workspaceManager.activeLayoutKind(for: workspaceId) == .dwindle {
            return dwindleEngine?.contentFrame(for: token, in: workspaceId)
        }
        guard let engine = niriEngine, let context = mouseEventHandler.liveColumnContext(for: workspaceId),
              let window = engine.findNode(for: token, in: workspaceId),
              let column = engine.findColumn(containing: window, in: workspaceId)
        else { return nil }
        return engine.liveWindowFrame(
            of: window, in: column, context: context, state: workspaceManager.niriViewportState(for: workspaceId)
        )
    }
}
