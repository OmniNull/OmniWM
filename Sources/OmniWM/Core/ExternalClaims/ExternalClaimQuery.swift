// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMExternalClaims
import OmniWMIPC

extension IPCQueryRouter {
    func externalClaimsResult() -> IPCExternalClaimsQueryResult {
        let coordinator = controller.externalClaimCoordinator
        let snapshot = coordinator.snapshot
        let mainDisplayID = coordinator.mainDisplayIDProvider()
        let requested = snapshot.displays + coordinator.resolvedDisplayClaims.filter { resolved in
            !snapshot.displays.contains(resolved)
        }
        let refused = requested.filter { $0.id == mainDisplayID }
        let rawDisplays = coordinator.rawMonitorProvider()
        let effective = requested.filter { claim in
            claim.id != mainDisplayID && rawDisplays.contains { display in
                claim.matches(
                    id: display.displayId,
                    uuid: display.displayUUID.flatMap(UUID.init(uuidString:))
                )
            }
        }

        return IPCExternalClaimsQueryResult(
            protocolVersion: ExternalClaimProtocol.version,
            enabled: coordinator.isEnabled,
            session: coordinator.currentSession?.uuidString,
            revision: snapshot.revision,
            activeProducerCount: snapshot.activeProducerCount,
            producers: snapshot.producers.map { producer in
                IPCExternalClaimProducerSummary(
                    id: producer.identity.id.uuidString,
                    pid: producer.identity.pid,
                    name: producer.identity.name,
                    generation: producer.generation,
                    displayCount: producer.displays.count,
                    windowCount: producer.windows.count,
                    reservationCount: producer.displayReservations.count
                )
            },
            requestedDisplays: requested.map {
                IPCExternalClaimDisplayEntry(id: Int($0.id), uuid: $0.uuid?.uuidString)
            },
            effectiveDisplays: effective.map {
                IPCExternalClaimDisplayEntry(id: Int($0.id), uuid: $0.uuid?.uuidString)
            },
            refusedMainDisplays: refused.map {
                IPCExternalClaimDisplayEntry(id: Int($0.id), uuid: $0.uuid?.uuidString)
            },
            reservations: snapshot.displayReservations.map {
                IPCExternalClaimReservationEntry(
                    token: $0.token.uuidString,
                    vendorID: Int($0.vendorID),
                    productID: Int($0.productID),
                    serialNumber: Int($0.serialNumber),
                    name: $0.name
                )
            },
            boundWindowClaimCount: coordinator.boundWindowClaimCount,
            notYetBoundWindows: coordinator.unboundWindowClaims.map {
                IPCExternalClaimWindowEntry(id: Int($0.id), ownerPID: $0.ownerPID)
            }
        )
    }
}
