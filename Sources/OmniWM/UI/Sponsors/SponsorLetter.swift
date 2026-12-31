// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct SponsorLetter: Equatable {
    static let promise = [
        "For as long as OmniWM lives, at least half",
        "of each month’s sponsorship money goes",
        "to that month’s contributors and maintainers."
    ]

    let greeting: String
    let thanks: [String]

    @MainActor
    init(to person: SponsorsModel.Person?, of count: Int) {
        let everyone = ["Thank you for keeping OmniWM free", "for everyone, with no hidden paywalls."]
        guard let person else {
            greeting = "Dear friends,"
            thanks = everyone
            return
        }
        guard let name = person.sponsor.name else {
            greeting = "Dear friend,"
            thanks = everyone + ["Want your name here?", "Make your sponsorship public on GitHub."]
            return
        }
        greeting = "Dear \(name),"
        thanks = [
            person.sponsor.placeIsUnsure == true
                ? "Thank you for sponsoring OmniWM."
                : "You were the \(Self.ordinal(person.id + 1)) person to sponsor OmniWM.",
            person.id + 1 == count
                ? "Without you, this ring wouldn’t be complete."
                : "Without you, the rings after yours wouldn’t be there.",
            "Thank you for keeping it free for everyone,",
            "with no hidden paywalls."
        ]
    }

    static func ordinal(_ place: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: place)) ?? "\(place)"
    }
}
