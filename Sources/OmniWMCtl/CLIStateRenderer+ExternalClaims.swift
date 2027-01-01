// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMIPC

extension CLIStateRenderer {
    static func formattedExternalClaims(
        _ payload: IPCExternalClaimsQueryResult,
        format: CLIOutputFormat
    ) -> String {
        let tables = [
            CLITableRenderer.formatRows(
                headers: externalClaimsSummaryHeaders,
                rows: [[
                    String(payload.protocolVersion),
                    String(payload.enabled),
                    String(payload.active),
                    payload.session ?? "-",
                    String(payload.revision),
                    String(payload.producers.count),
                    String(payload.requestedDisplays.count),
                    String(payload.claimedDisplays),
                    String(payload.reservations.count),
                    String(payload.heldWindows),
                    String(payload.boundWindowClaimCount),
                    String(payload.notYetBoundWindows.count),
                    payload.status ?? "-"
                ]],
                format: format
            ),
            CLITableRenderer.formatRows(
                headers: externalClaimsProducerHeaders,
                rows: payload.producers.map {
                    [
                        $0.id,
                        $0.name ?? "-",
                        String($0.pid),
                        String($0.generation),
                        String($0.displays),
                        String($0.displayReservations),
                        String($0.windows),
                        String($0.ownerReservations)
                    ]
                },
                format: format
            ),
            CLITableRenderer.formatRows(
                headers: externalClaimsResourceHeaders,
                rows: externalClaimResources(payload),
                format: format
            )
        ]
        return tables.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static let externalClaimsSummaryHeaders = [
        "PROTOCOL", "ENABLED", "ACTIVE", "SESSION", "REVISION", "PRODUCERS", "REQUESTED DISPLAYS",
        "EFFECTIVE DISPLAYS", "RESERVATIONS", "HELD WINDOWS", "BOUND WINDOWS", "UNBOUND WINDOWS", "STATUS"
    ]
    static let externalClaimsProducerHeaders = [
        "ID", "NAME", "PID", "GENERATION", "DISPLAYS", "RESERVATIONS", "WINDOWS", "OWNERS"
    ]
    static let externalClaimsResourceHeaders = ["RESOURCE", "ID", "DETAIL"]

    private static func externalClaimResources(_ payload: IPCExternalClaimsQueryResult) -> [[String]] {
        var resources: [[String]] = []
        resources.reserveCapacity(
            payload.requestedDisplays.count + payload.effectiveDisplays.count + payload.refusedMainDisplays.count
                + payload.reservations.count + payload.notYetBoundWindows.count
        )
        for display in payload.requestedDisplays {
            resources.append(["requested-display", String(display.id), display.uuid ?? "-"])
        }
        for display in payload.effectiveDisplays {
            resources.append(["effective-display", String(display.id), display.uuid ?? "-"])
        }
        for display in payload.refusedMainDisplays {
            resources.append(["refused-main-display", String(display.id), display.uuid ?? "-"])
        }
        for reservation in payload.reservations {
            let descriptor = "\(reservation.vendorID)/\(reservation.productID)/\(reservation.serialNumber)"
            resources.append(["reservation", reservation.token, descriptor + " " + reservation.name])
        }
        for window in payload.notYetBoundWindows {
            resources.append(["unbound-window", String(window.id), String(window.ownerPID)])
        }
        return resources
    }
}
