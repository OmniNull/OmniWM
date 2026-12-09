// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@MainActor
final class ShellDesktopPresentations {
    enum Kind {
        case picker
        case preview
    }

    struct Reservation: Equatable {
        let kind: Kind
        fileprivate let id: UInt64
    }

    var platform = ShellDesktopPlatform.appKit
    private var sequence: UInt64 = 0
    private var picker: Reservation?
    private var preview: Reservation?

    func reserve(_ kind: Kind) -> Reservation? {
        switch kind {
        case .picker: guard picker == nil else { return nil }
        case .preview: guard preview == nil else { return nil }
        }
        sequence &+= 1
        let reservation = Reservation(kind: kind, id: sequence)
        switch kind {
        case .picker: picker = reservation
        case .preview: preview = reservation
        }
        return reservation
    }

    func release(_ reservation: Reservation) {
        switch reservation.kind {
        case .picker: if picker == reservation { picker = nil }
        case .preview: if preview == reservation { preview = nil }
        }
    }
}
