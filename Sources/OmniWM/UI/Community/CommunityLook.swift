// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMCatalog
import SwiftUI

struct CommunityLook: Equatable {
    enum Art: Equatable {
        case symbol
        case petals
        case rain
    }

    struct Swatch: Equatable {
        let top: Int
        let bottom: Int
        var ink = 0xFFFFFF

        var gradient: LinearGradient {
            LinearGradient(colors: [Color(rgb: top), Color(rgb: bottom)], startPoint: .top, endPoint: .bottom)
        }
    }

    let light: Swatch
    let dark: Swatch
    var symbol = "menubar.rectangle"
    var art = Art.symbol
    var isWide = false
    var showsEnd = false

    func swatch(_ scheme: ColorScheme) -> Swatch {
        scheme == .dark ? dark : light
    }
}

extension CommunityLook {
    private init(
        _ swatch: Swatch, dark: Swatch? = nil, art: Art = .symbol, isWide: Bool = false, showsEnd: Bool = false
    ) {
        self.init(light: swatch, dark: dark ?? swatch, art: art, isWide: isWide, showsEnd: showsEnd)
    }

    @MainActor
    init(for listing: CommunityListing, in catalog: CommunityCatalog) {
        self = Self.own(listing) ?? Self(for: listing, shade: catalog.shades[listing.id])
    }

    @MainActor
    init(for listing: CommunityListing, shade: Int?) {
        let swatch = Self.chosenColor(of: listing) ?? Self.automatic[(shade ?? 0) % Self.automatic.count]
        self.init(light: swatch, dark: swatch, symbol: Self.symbol(of: listing))
    }

    static func own(_ listing: CommunityListing) -> Self? {
        listing.isOfficial ? styles.first { $0.key == listing.name }?.value : nil
    }

    static let styles: KeyValuePairs<String, Self> = [
        "celestial": Self(
            Swatch(top: 0xF6DCE6, bottom: 0xEBC4D5, ink: 0x4A1D31), dark: Swatch(
                top: 0x5C304D,
                bottom: 0x33192B,
                ink: 0xFFC2D9
            )
        ),
        "nocturne": Self(
            Swatch(top: 0xE6E5FC, bottom: 0xD3D0F7, ink: 0x0D0D3D), dark: Swatch(
                top: 0x0B0B30,
                bottom: 0x050518,
                ink: 0xFFF19A
            ),
            isWide: true
        ),
        "sakura": Self(Swatch(top: 0xFFE4EA, bottom: 0xFFF4EE, ink: 0x6B2442), art: .petals, isWide: true),
        "matrix": Self(Swatch(top: 0x03170A, bottom: 0x010C05, ink: 0x8CFFAE), art: .rain, isWide: true),
        "lake": Self(
            Swatch(top: 0x9CCFF4, bottom: 0xC4E3F8, ink: 0x0F2C45),
            dark: Swatch(top: 0x338CDB, bottom: 0x174A82)
        ),
        "vitreus": Self(Swatch(top: 0x33616F, bottom: 0x66A09E), showsEnd: true),
        "wayline": Self(
            Swatch(top: 0xE9EAF4, bottom: 0xD8DAEB, ink: 0x2A2C3F), dark: Swatch(
                top: 0x2B2C42,
                bottom: 0x191A29,
                ink: 0xF2B79A
            ),
            isWide: true
        ),
        "lefty": Self(
            Swatch(top: 0xDDE1E8, bottom: 0xC9CFDA, ink: 0x1B1E26),
            dark: Swatch(top: 0x3B3F4A, bottom: 0x23252C)
        )
    ]

    private static let colors: KeyValuePairs<String, Swatch> = [
        "red": Swatch(top: 0xF27464, bottom: 0xBE3B32), "orange": Swatch(top: 0xFF9F3F, bottom: 0xDB6414),
        "yellow": Swatch(top: 0xE2A92B, bottom: 0xB0790A), "green": Swatch(top: 0x2FA866, bottom: 0x0F7541),
        "mint": Swatch(top: 0x2FB8A4, bottom: 0x0C8474), "teal": Swatch(top: 0x2DB59A, bottom: 0x0B7A67),
        "cyan": Swatch(top: 0x4FB6D8, bottom: 0x1779A6), "blue": Swatch(top: 0x3D8BFF, bottom: 0x1A55D6),
        "indigo": Swatch(top: 0x7F8CF2, bottom: 0x4450C4), "purple": Swatch(top: 0x9A73F5, bottom: 0x5B32CE),
        "pink": Swatch(top: 0xF76C9A, bottom: 0xC23069), "brown": Swatch(top: 0xA9835C, bottom: 0x735130),
        "gray": Swatch(top: 0x7B8798, bottom: 0x4B5566)
    ]

    private static let automatic = ["purple", "teal", "orange", "pink", "cyan", "red", "indigo", "blue"]
        .compactMap { name in colors.first { $0.key == name }?.value }

    private static func chosenColor(of listing: CommunityListing) -> Swatch? {
        for tag in listing.tags {
            if let color = colors.first(where: { $0.key == tag.lowercased() }) { return color.value }
        }
        return nil
    }

    static func shades(for listings: [CommunityListing]) -> [CommunityListing.ID: Int] {
        var shades: [CommunityListing.ID: Int] = [:]
        let guests = listings.lazy.filter { !$0.isOfficial }
        for (maker, things) in Dictionary(grouping: guests, by: { $0.owner?.lowercased() ?? "" }) {
            let start = maker.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF }
            let names = Set(things.lazy.filter { chosenColor(of: $0) == nil }.map(\.name)).sorted()
            let steps = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, start + $0) })
            for thing in things { shades[thing.id] = steps[thing.name] }
        }
        return shades
    }

    @MainActor
    private static func symbol(of listing: CommunityListing) -> String {
        guard let icon = listing.package?.icon, CommunitySymbols.contains(icon) else { return symbol(for: listing) }
        return icon
    }

    private static func symbol(for listing: CommunityListing) -> String {
        switch listing.category {
        case .system: "gauge.with.dots.needle.50percent"
        case .workspacesAndWindows,
             .workspacesAndDisplays: "rectangle.split.3x1"
        case .media: "play.circle.fill"
        case .network: "network"
        case .productivity: "checklist"
        case .utilities: "wrench.and.screwdriver.fill"
        case .shortcutsAndModes: "keyboard.fill"
        case .rulesAndPlacement: "macwindow.on.rectangle"
        case .navigationAndFocus: "scope"
        case .layoutAndSizing: "rectangle.3.group.fill"
        case .eventsAndAutomation: "bolt.fill"
        case .appLaunching: "app.connected.to.app.below.fill"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        case .fullProfile,
             .bar,
             .island,
             .adaptive,
             .other,
             nil: symbol(for: listing.kind)
        }
    }

    private static func symbol(for kind: CatalogKind) -> String {
        switch kind {
        case .style: "menubar.rectangle"
        case .widget: "puzzlepiece.extension.fill"
        case .palette: "paintpalette.fill"
        case .app: "macwindow"
        case .flex: "bolt.fill"
        }
    }
}

@MainActor
private enum CommunitySymbols {
    private static var known: [String: Bool] = [:]

    static func contains(_ name: String) -> Bool {
        if let answer = known[name] { return answer }
        let answer = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        known[name] = answer
        return answer
    }
}

extension Color {
    init(rgb: Int) {
        self.init(
            red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255
        )
    }
}
