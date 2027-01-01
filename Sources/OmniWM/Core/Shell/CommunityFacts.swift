// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CommunityFact: Equatable, Identifiable {
    enum Tone {
        case warning
        case notice
        case quiet
    }

    let symbol: String
    let text: String
    let tone: Tone

    var id: String {
        text
    }
}

extension CommunityCatalog.PreparedPackage {
    var facts: [CommunityFact] {
        [
            listing.maker, listing.programsFact(programs), listing.abilityFact, listing.recipeFact(with: nil),
            listing.networkFact(programs)
        ].compactMap(\.self)
    }
}

extension CommunityListing {
    func facts(with partner: CommunityListing? = nil) -> [CommunityFact] {
        [maker, programsFact(programs), recipeFact(with: partner), networkFact(programs)].compactMap(\.self)
    }

    var maker: CommunityFact {
        let ours = ShellGitHubStyleSource.officialOwner
        guard !isOfficial else {
            let guest = author.flatMap { $0 == ours ? nil : $0 }
            return CommunityFact(
                symbol: "checkmark.seal.fill",
                text: guest.map { "Made by \($0), checked by OmniWM." } ?? "Made by OmniWM.", tone: .quiet
            )
        }
        guard owner != ours else {
            return CommunityFact(
                symbol: "person.fill", text: "From \(ours), who also makes OmniWM. It wasn’t checked separately.",
                tone: .notice
            )
        }
        let origin = owner.map { "From \($0). " } ?? ""
        return CommunityFact(
            symbol: "person.fill.questionmark", text: origin + "Nobody at OmniWM checked it.", tone: .warning
        )
    }

    fileprivate func programsFact(_ programs: [String]?) -> CommunityFact? {
        guard let programs else {
            return CommunityFact(
                symbol: "questionmark.circle", text: "Its files are checked for programs before anything is added.",
                tone: .notice
            )
        }
        guard !programs.isEmpty else { return nil }
        let subject = programs.count == 1 ? "Runs a program" : "Runs \(programs.count) programs"
        let pronoun = programs.count == 1 ? "It" : "They"
        return CommunityFact(
            symbol: "apple.terminal.fill",
            text: "\(subject) with your full rights. \(pronoun) can go on the internet, "
                + "and may keep running after you remove \(title).",
            tone: .warning
        )
    }

    fileprivate func recipeFact(with partner: CommunityListing?) -> CommunityFact? {
        if kind == .flex {
            return CommunityFact(
                symbol: "bolt.fill",
                text: "Arrives turned off. While it’s on, it can set shortcuts, change windows and start programs.",
                tone: .notice
            )
        }
        guard partner?.kind == .flex else { return nil }
        return CommunityFact(
            symbol: "bolt.fill",
            text: "There’s a recipe that goes with it. It arrives turned off. "
                + "While it’s on, it can set shortcuts, change windows and start programs.",
            tone: .notice
        )
    }

    fileprivate var abilityFact: CommunityFact? {
        guard kind != .flex else { return nil }
        let abilities = abilityLines.map { $0.prefix(1).lowercased() + $0.dropFirst() }
        return CommunityFact(
            symbol: "hand.tap.fill", text: "It can \(abilities.formatted(.list(type: .and))).", tone: .notice
        )
    }

    fileprivate func networkFact(_ programs: [String]?) -> CommunityFact? {
        let hosts = capabilities.network
        guard hosts.isEmpty else {
            return CommunityFact(
                symbol: "network", text: "Asks before it connects to \(hosts.formatted(.list(type: .and))).",
                tone: .notice
            )
        }
        guard programs?.isEmpty == true, kind == .widget || kind == .app else { return nil }
        return CommunityFact(symbol: "wifi.slash", text: "Asks for no internet access.", tone: .quiet)
    }
}
