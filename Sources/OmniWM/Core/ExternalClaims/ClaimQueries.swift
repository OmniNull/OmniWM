// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMExternalClaims

struct ClaimInspection {
    var requestedDisplays: [ClaimedDisplay] = []
    var effectiveDisplays: [ClaimedDisplay] = []
    var refusedMainDisplays: [ClaimedDisplay] = []
    var reservations: [ClaimedDisplayReservation] = []
    var boundWindows = 0
    var unboundWindows: [ClaimedWindow] = []
}

extension ExternalClaims {
    func holdsWindow(id: UInt32, ownerPID: pid_t) -> Bool {
        windows.bindings[WindowToken(pid: ownerPID, windowId: Int(id))] != nil
    }

    var heldWindowCount: Int {
        windows.bindings.count
    }

    var claimedDisplayCount: Int {
        screens.excluded.count
    }

    var claimedMonitors: [Monitor] {
        var monitors: [Monitor] = []
        for display in screens.raw where screens.excluded.contains(display.monitor.displayId) {
            monitors.append(display.monitor)
        }
        return monitors
    }

    func inspection() -> ClaimInspection {
        var report = ClaimInspection()
        var requested: Set<ClaimedDisplay> = []
        var requestedWindows: Set<ClaimedWindow> = []
        let producers = snapshot?.producers ?? []
        for producer in producers {
            for display in producer.displays where requested.insert(display).inserted {
                report.requestedDisplays.append(display)
            }
            report.reservations.append(contentsOf: producer.displayReservations)
            for window in producer.windows where producers.count == 1 || requestedWindows.insert(window).inserted {
                if windows.bindings[window.token]?.ref == nil {
                    report.unboundWindows.append(window)
                } else {
                    report.boundWindows += 1
                }
            }
        }
        for display in screens.boundReservationDisplays where requested.insert(display).inserted {
            report.requestedDisplays.append(display)
        }
        var mainDisplay: CGDirectDisplayID?
        for display in screens.raw {
            if screens.excluded.contains(display.monitor.displayId) {
                report.effectiveDisplays.append(display.identity)
            } else if display.monitor.isMain {
                mainDisplay = display.monitor.displayId
            }
        }
        if let mainDisplay {
            for display in report.requestedDisplays where display.id == mainDisplay {
                report.refusedMainDisplays.append(display)
            }
        }
        return report
    }
}
