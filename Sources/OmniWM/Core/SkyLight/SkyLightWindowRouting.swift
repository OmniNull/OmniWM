// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct SkyLightWindowRouting: Sendable {
    typealias CopyRecordsFunc = @convention(c) (Int32, CGPoint) -> Unmanaged<CFDictionary>?
    typealias ConnectionPIDFunc = @convention(c) (Int32, UnsafeMutablePointer<pid_t>) -> CGError
    typealias FindWindowFunc = @convention(c) (
        _ connection: Int32, _ aboveIt: UInt32, _ order: Int32, _ options: Int32, _ point: UnsafePointer<CGPoint>,
        _ windowPoint: UnsafeMutablePointer<CGPoint>, _ window: UnsafeMutablePointer<UInt32>,
        _ owner: UnsafeMutablePointer<Int32>
    ) -> CGError

    static let live: SkyLightWindowRouting? = {
        var resolver = SkyLightSymbolResolver()
        guard let copyRecords = resolver.resolveOptional(
                  "SLSCopyWindowRoutingRecordsForScreenLocation", as: CopyRecordsFunc.self
              ), let connectionPID = resolver.resolveOptional("SLSConnectionGetPID", as: ConnectionPIDFunc.self),
              let findWindow = resolver.resolveOptional("SLSFindWindowAndOwner", as: FindWindowFunc.self)
        else { return nil }
        return SkyLightWindowRouting(
            mainConnectionID: resolver.resolve(
                "SLSMainConnectionID", as: SkyLightConnectionFunctions.MainConnectionIDFunc.self
            ),
            copyRecords: copyRecords,
            connectionPID: connectionPID,
            findWindow: findWindow
        )
    }()

    static let retryInterval: TimeInterval = 0.008

    let mainConnectionID: SkyLightConnectionFunctions.MainConnectionIDFunc
    let copyRecords: CopyRecordsFunc
    let connectionPID: ConnectionPIDFunc
    let findWindow: FindWindowFunc

    func sendsClicksBelow(_ window: UInt32, at point: CGPoint) -> Bool {
        receiver(at: point, below: 0) == receiver(at: point, below: window)
    }

    private func receiver(at point: CGPoint, below window: UInt32) -> UInt32 {
        var point = point, windowPoint = CGPoint.zero
        var receiver: UInt32 = 0, owner: Int32 = 0
        _ = findWindow(mainConnectionID(), window, 1, 0, &point, &windowPoint, &receiver, &owner)
        return receiver
    }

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
