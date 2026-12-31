// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension SkyLight {
    typealias SetConnectionPropertyFunc = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> CGError

    private nonisolated static let cursorFunctions = {
        var resolver = SkyLightSymbolResolver()
        return (
            connection: resolver.resolveOptional(
                "SLSMainConnectionID", as: SkyLightConnectionFunctions.MainConnectionIDFunc.self
            ),
            setProperty: resolver.resolveOptional("SLSSetConnectionProperty", as: SetConnectionPropertyFunc.self)
        )
    }()

    @discardableResult
    nonisolated static func setsCursorInBackground(_ allowed: Bool) -> Bool {
        guard let connection = cursorFunctions.connection?(), let setProperty = cursorFunctions.setProperty
        else { return false }
        return setProperty(connection, connection, "SetsCursorInBackground" as CFString, allowed as CFBoolean)
            == .success
    }
}
