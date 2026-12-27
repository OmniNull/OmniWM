// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMExternalClaims

struct ClaimOutcomes {
    var skipped: [UUID: [ClaimSkip]] = [:]
    var pending: Set<UUID> = []

    mutating func refuse(_ producer: UUID, _ resource: ClaimSkip.Resource, _ reason: String) {
        skipped[producer, default: []].append(ClaimSkip(resource, reason: reason))
    }

    func decisions(for snapshot: ClaimSnapshot) -> [ClaimDecision] {
        snapshot.producers.compactMap { producer in
            guard !pending.contains(producer.producerID) else { return nil }
            return ClaimDecision(
                producerID: producer.producerID, generation: producer.generation,
                skipped: skipped[producer.producerID] ?? []
            )
        }
    }
}

struct ClaimReservationKey: Hashable {
    let producer: UUID
    let token: String
}

struct ClaimDisplay: Equatable {
    let monitor: Monitor
    let windowServerFrame: CGRect
    let vendor: UInt32
    let product: UInt32
    let serial: UInt32

    @MainActor static func current() -> [ClaimDisplay] {
        Monitor.sampleScreens(preserveAmbiguousUUIDs: true).map {
            ClaimDisplay(
                monitor: $0, windowServerFrame: CGDisplayBounds($0.displayId),
                vendor: CGDisplayVendorNumber($0.displayId),
                product: CGDisplayModelNumber($0.displayId), serial: CGDisplaySerialNumber($0.displayId)
            )
        }
    }

    var identity: ClaimedDisplay {
        ClaimedDisplay(id: monitor.displayId, uuid: monitor.displayUUID.flatMap(UUID.init(uuidString:)))
    }

    func matches(_ request: ClaimedDisplayReservation) -> Bool {
        vendor == request.vendorID && product == request.productID && serial == request.serialNumber
            && monitor.name == request.name
    }
}

@MainActor
struct ClaimedScreens: ~Copyable {
    private struct Reservation {
        let descriptor: ClaimedDisplayReservation
        var bound: ClaimedDisplay?
        var refusal: String?
    }

    private var reservations: [ClaimReservationKey: Reservation] = [:]
    private(set) var excluded: Set<CGDirectDisplayID> = []
    private(set) var bounds: [ExternalDisplayBounds] = []
    private(set) var raw: [ClaimDisplay] = []

    var boundReservationDisplays: [ClaimedDisplay] {
        var displays: [ClaimedDisplay] = []
        for reservation in reservations.values {
            if let bound = reservation.bound { displays.append(bound) }
        }
        displays.sort { $0.id < $1.id }
        return displays
    }

    borrowing func containsCenter(of window: CGRect, inAppKit: Bool = false) -> Bool {
        bounds.containsCenter(of: window, inAppKit: inAppKit)
    }

    mutating func resolve(
        _ snapshot: ClaimSnapshot, on screens: [ClaimDisplay], outcomes: inout ClaimOutcomes
    ) -> [Monitor] {
        raw = screens
        excluded.removeAll(keepingCapacity: true)
        updateReservations(snapshot)
        bindReservations()
        for producer in snapshot.producers {
            let owner = producer.producerID
            for descriptor in producer.displayReservations {
                let key = ClaimReservationKey(producer: owner, token: descriptor.token)
                guard let reservation = reservations[key] else { continue }
                if let reason = reservation.refusal {
                    outcomes.refuse(owner, .reservation(token: key.token), reason)
                } else if let bound = reservation.bound {
                    apply(bound, producer: owner, resource: .reservation(token: key.token), outcomes: &outcomes)
                }
            }
            for display in producer.displays {
                apply(display, producer: owner, resource: .display(id: display.id), outcomes: &outcomes)
            }
        }
        bounds = screens.compactMap {
            guard excluded.contains($0.monitor.displayId) else { return nil }
            return ExternalDisplayBounds(appKit: $0.monitor.frame, windowServer: $0.windowServerFrame)
        }
        return Monitor.discardingAmbiguousDisplayUUIDs(in: screens.compactMap {
            excluded.contains($0.monitor.displayId) ? nil : $0.monitor
        })
    }

    private mutating func updateReservations(_ snapshot: ClaimSnapshot) {
        var next: [ClaimReservationKey: Reservation] = [:]
        for producer in snapshot.producers {
            for descriptor in producer.displayReservations {
                let key = ClaimReservationKey(producer: producer.producerID, token: descriptor.token)
                if let existing = reservations[key], existing.descriptor == descriptor {
                    next[key] = existing
                } else {
                    let present = raw.contains { $0.matches(descriptor) }
                    next[key] = Reservation(descriptor: descriptor, refusal: present ? "alreadyPresent" : nil)
                }
            }
        }
        reservations = next
    }

    private mutating func bindReservations() {
        let occupied = Set(reservations.values.compactMap(\.bound))
        var candidates: [ClaimReservationKey: [ClaimedDisplay]] = [:]
        var counts: [ClaimedDisplay: Int] = [:]
        for (key, reservation) in reservations where reservation.bound == nil && reservation.refusal == nil {
            for display in raw where display.matches(reservation.descriptor) && !occupied.contains(display.identity) {
                candidates[key, default: []].append(display.identity)
                counts[display.identity, default: 0] += 1
            }
        }
        for (key, matches) in candidates {
            if matches.count == 1, let display = matches.first, counts[display] == 1 {
                reservations[key]?.bound = display
            } else {
                reservations[key]?.refusal = "ambiguousDisplayReservation"
            }
        }
    }

    private mutating func apply(
        _ display: ClaimedDisplay, producer: UUID, resource: ClaimSkip.Resource, outcomes: inout ClaimOutcomes
    ) {
        guard let screen = raw.first(where: { $0.monitor.displayId == display.id }) else {
            outcomes.refuse(producer, resource, "displayNotPresent")
            return
        }
        guard screen.identity == display else {
            outcomes.refuse(producer, resource, "displayMismatch")
            return
        }
        guard !screen.monitor.isMain else {
            outcomes.refuse(producer, resource, "mainDisplay")
            return
        }
        excluded.insert(display.id)
    }
}

extension [ExternalDisplayBounds] {
    @inline(never)
    func containsCenter(of window: CGRect, inAppKit: Bool = false) -> Bool {
        guard window.size.width > 0, window.size.height > 0 else { return false }
        let x = window.origin.x + window.size.width / 2
        let y = window.origin.y + window.size.height / 2
        for display in self {
            let frame = inAppKit ? display.appKit : display.windowServer
            if x >= frame.origin.x, x < frame.origin.x + frame.size.width,
               y >= frame.origin.y, y < frame.origin.y + frame.size.height
            {
                return true
            }
        }
        return false
    }

    func containsWindow(_ frame: CGRect?, fallbackAppKitFrame: CGRect?) -> Bool {
        guard !isEmpty else { return false }
        if let fallbackAppKitFrame, WindowAdmissionGeometryEvidence.usableFrame(frame) == nil {
            guard let usable = WindowAdmissionGeometryEvidence.usableFrame(fallbackAppKitFrame) else { return false }
            return containsCenter(of: usable, inAppKit: true)
        }
        guard let frame else { return false }
        return containsCenter(of: frame)
    }
}
