// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct NewYearGreeting {
    static let year = 2027

    static var shipped: NewYearGreeting {
        NewYearGreeting(names: text("names").split(separator: "\n").map(String.init))
    }

    let names: [String]
    let title = "Happy New Year ♥️"
    let signature = "Barut"
    let action = "Start \(year)"

    var paragraphs: [String] {
        [
            """
            OmniWM came out on Christmas Day 2025 and raised the bar for tiling on the Mac. Thank you for giving it a \
            place on yours.
            """,
            """
            As Linus Torvalds said, “Talk is cheap. Show me the code.” Now we’re raising the bar again, with some \
            Steve Jobs spice: form matters too.
            """,
            """
            The greatest things were always created in unity, not with egos. You’ve reported bugs, shared ideas, \
            helped each other and sent code on GitHub, so all \(names.count) names are here, with my thanks.
            """,
            """
            The stamps honor a few of the people whose work got us here, in color if they’re still with us, in gray \
            if we’ve lost them. Every field has its own Nikola\u{A0}Tesla, be it biology, chemistry or physics.
            """,
            """
            That’s why I made OmniWM: to help you do what you love better, faster and easier, with more time for \
            what’s truly important.
            """,
            """
            It’s free and open source, with no hidden paywalls, and it stays that way. Tell a friend: it just might \
            be better than the paid apps.
            """,
            """
            Always respect your elders, for they hold true wisdom. Knowledge isn’t wisdom, just as spotting one \
            pattern doesn’t mean you understand the concept behind it in any form, shape or size.
            """,
            """
            May 2027 bring you and your closest ones health, joy and peace.
            God bless you all ♥️
            """
        ]
    }

    static var pictureCredits: [AttributedString] {
        text("credits").split(separator: "\n").compactMap { try? AttributedString(markdown: String($0)) }
    }

    static func isDue(greetedYear: Int?, now: Date, timeZone: TimeZone = .current) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard greetedYear != year, let end = calendar.date(from: DateComponents(year: year, month: 2, day: 1))
        else { return false }
        return now < end
    }

    static func resource(_ name: String) -> String {
        "new-year-\(year)-\(name)"
    }

    private static func text(_ name: String) -> String {
        Bundle.module.url(forResource: resource(name), withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
