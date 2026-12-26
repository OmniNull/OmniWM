// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension SkyLight {
    func windowPictureDeferred(for token: WindowToken) async throws -> CGImage? {
        try Task.checkCancellation()
        guard let wid = UInt32(exactly: token.windowId), wid != 0,
              let connection = windowInfoConnection(),
              let captureWindowList = surfaces.captureWindowList
        else { return nil }
        return try await connection.perform { [identity = SkyLightWindowIdentity(queries)] cid in
            guard identity.matches(token, windowId: wid, connectionId: cid) else { return nil }
            var windowId = wid
            guard let images = captureWindowList(
                cid, &windowId, 1, SkyLightSurfaceFunctions.fullBackingCaptureOptions
            )?.takeRetainedValue()
            else { return nil }
            return Self.firstCapturedImage(in: images)
        }
    }
}
