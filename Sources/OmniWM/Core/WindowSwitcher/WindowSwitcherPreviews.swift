// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@MainActor
struct WindowSwitcherPreviews {
    private var frames: [WindowHandle: (token: WindowToken, frame: OverviewPreviewFrame)] = [:]
    private var requests: [WindowHandle: OverviewPreviewRequest] = [:]

    mutating func expect(_ requests: [OverviewPreviewRequest]) {
        for request in requests { self.requests[request.handle] = request }
    }

    mutating func preview(for handle: WindowHandle, candidate: OverviewPreviewFrame?) -> OverviewPreviewFrame? {
        if let kept = frames[handle], kept.token == handle.id,
           requests[handle].map(kept.frame.covers) ?? true || (candidate?.pixelWidth ?? 0) <= kept.frame.pixelWidth
        {
            return kept.frame
        }
        frames[handle] = candidate.map { (handle.id, $0) }
        return candidate
    }

    mutating func removeAll() {
        frames.removeAll()
        requests.removeAll()
    }
}
