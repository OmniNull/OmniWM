// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct SkyLightWindowRouting: Sendable {
    typealias CopyRecordsFunc = @convention(c) (Int32, CGPoint) -> Unmanaged<CFDictionary>?
    typealias ConnectionPIDFunc = @convention(c) (Int32, UnsafeMutablePointer<pid_t>) -> CGError

    static let live: SkyLightWindowRouting? = {
        var resolver = SkyLightSymbolResolver()
        guard let copyRecords = resolver.resolveOptional(
            "SLSCopyWindowRoutingRecordsForScreenLocation", as: CopyRecordsFunc.self
        ), let connectionPID = resolver.resolveOptional("SLSConnectionGetPID", as: ConnectionPIDFunc.self)
        else { return nil }
        return SkyLightWindowRouting(
            mainConnectionID: resolver.resolve(
                "SLSMainConnectionID", as: SkyLightConnectionFunctions.MainConnectionIDFunc.self
            ),
            copyRecords: copyRecords,
            connectionPID: connectionPID
        )
    }()

    static let retryInterval: TimeInterval = 0.008

    let mainConnectionID: SkyLightConnectionFunctions.MainConnectionIDFunc
    let copyRecords: CopyRecordsFunc
    let connectionPID: ConnectionPIDFunc

    func receivers(at point: CGPoint) -> some Sequence<pid_t?> {
        let routing = copyRecords(mainConnectionID(), point)?.takeRetainedValue() as NSDictionary?
        let records = routing?["Routing Records"] as? [NSDictionary] ?? []
        return records.lazy.map { record in
            var pid: pid_t = 0
            guard let connection = record["Connection ID"] as? Int32,
                  connectionPID(connection, &pid) == .success
            else { return nil }
            return pid
        }
    }
}
