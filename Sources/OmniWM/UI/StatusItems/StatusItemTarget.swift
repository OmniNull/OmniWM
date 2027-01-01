// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct StatusItemTarget: Equatable, Hashable, Sendable {
    let bundleID: String
    let ordinal: Int
    let identifier: String?

    init(bundleID: String, ordinal: Int, identifier: String?) {
        self.bundleID = bundleID
        self.ordinal = ordinal
        self.identifier = identifier
    }

    init?(_ raw: String) {
        if let tilde = raw.firstIndex(of: "~") {
            let identifier = raw[raw.index(after: tilde)...]
            guard tilde != raw.startIndex, !identifier.isEmpty else { return nil }
            self.init(bundleID: String(raw[..<tilde]), ordinal: 0, identifier: String(identifier))
        } else if let key = MenuBarItemKey(shellID: raw) {
            guard !key.bundleID.isEmpty, key.ordinal >= 0 else { return nil }
            self.init(bundleID: key.bundleID, ordinal: key.ordinal, identifier: nil)
        } else {
            guard !raw.isEmpty else { return nil }
            self.init(bundleID: raw, ordinal: 0, identifier: nil)
        }
    }

    func item(
        in items: [ResolvedMenuBarItem],
        on display: CGRect,
        displays: [CGRect]
    ) -> ResolvedMenuBarItem? {
        let shown = Self.shown(items.filter { $0.key.bundleID == bundleID }, on: display, displays: displays)
        guard let index = index(inShown: shown) else { return nil }
        return shown[index]
    }

    func index(inShown shown: [ResolvedMenuBarItem]) -> Int? {
        guard let identifier else { return shown.indices.contains(ordinal) ? ordinal : nil }
        var match: Int?
        for index in shown.indices where shown[index].semanticIdentity?.identifier == identifier {
            guard match == nil else { return nil }
            match = index
        }
        return match
    }

    func nativeItem(in items: [ResolvedMenuBarItem], on display: CGRect) -> ResolvedMenuBarItem? {
        var remaining = ordinal
        var match: Int?
        for index in items.indices where items[index].key.bundleID == bundleID
            && display.contains(items[index].bounds.center)
        {
            if let identifier {
                guard items[index].semanticIdentity?.identifier == identifier else { continue }
                guard match == nil else { return nil }
                match = index
            } else {
                if remaining == 0 { return items[index] }
                remaining -= 1
            }
        }
        return match.map { items[$0] }
    }

    static func shown(
        _ items: [ResolvedMenuBarItem],
        on display: CGRect,
        displays: [CGRect]
    ) -> [ResolvedMenuBarItem] {
        var placed: [Int?] = []
        placed.reserveCapacity(items.count)
        var first: Int?
        var spansDisplays = false
        for item in items {
            let center = item.bounds.center
            let index = displays.firstIndex { $0.contains(center) }
            placed.append(index)
            guard let index else { continue }
            if let first, first != index { spansDisplays = true }
            first = first ?? index
        }
        guard spansDisplays else { return items }
        return zip(items, placed).compactMap { item, index in
            index.map { displays[$0] } == display ? item : nil
        }
    }
}
