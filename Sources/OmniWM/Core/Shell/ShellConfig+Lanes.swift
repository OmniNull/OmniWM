// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellConfig {
    static func bundledWidget(_ name: String) -> URL? {
        guard ShellSlotID.isValid(name) else { return nil }
        let base = ShellSlotID.base(name)
        return isName(base) ? ShellDefaults.bundledFile("widgets/\(base)/init.luau") : nil
    }

    func widget(_ name: String) -> URL? {
        guard ShellSlotID.isValid(name) else { return nil }
        let base = ShellSlotID.base(name)
        return Self.isName(base) ? file("widgets/\(base)/init.luau") : nil
    }

    func builtInWidget(_ name: String, replacing source: URL) -> URL? {
        guard ShellSlotID.isValid(name) else { return nil }
        let base = ShellSlotID.base(name)
        guard Self.isName(base) else { return nil }
        let managed = directories.last?.appendingPathComponent("widgets/\(base)/init.luau")
        return [Self.bundledWidget(base), managed].lazy.compactMap(\.self).first {
            $0.standardizedFileURL != source.standardizedFileURL
                && FileManager.default.fileExists(atPath: $0.path)
        }
    }

    func placesSameWidgets(as other: ShellConfig) -> Bool {
        leading == other.leading && center == other.center && trailing == other.trailing
            && drawers == other.drawers && directories == other.directories && island == other.island
    }

    var widgetReferences: [String] {
        leading + center + trailing + [hiddenBarWidget, systemStatsWidget, island?.root].compactMap(\.self)
            + drawers.flatMap(\.widgets)
    }

    func resolvedWidget(_ name: String, includingUnplacedBarComponents: Bool = false) -> URL? {
        if let source = widget(name) ?? Self.bundledWidget(name) { return source }
        let base = ShellSlotID.base(name)
        guard ShellSlotID.isValid(name),
              includingUnplacedBarComponents || barLane(of: name) != nil,
              base != island?.root, base != hiddenBarWidget,
              let descriptor = try? ShellComponentCatalog.load(base, directories: directories),
              descriptor.views.contains("bar")
        else { return nil }
        return descriptor.folder.appendingPathComponent(ShellComponentCatalog.sourceName)
    }

    func barLane(of widget: String) -> ShellLane? {
        ShellLane.allCases.first { lane in
            switch lane {
            case .leading: leading.contains(widget)
            case .center: center.contains(widget)
            case .trailing: trailing.contains(widget)
            }
        }
    }

    func lane(of widget: String) -> (lane: ShellLane, rank: Int) {
        if let index = leading.firstIndex(of: widget) {
            return (.leading, index)
        }
        if let index = center.firstIndex(of: widget) {
            return (.center, index)
        }
        return (.trailing, trailing.firstIndex(of: widget) ?? trailing.count)
    }

    static func showsIndicators(_ widget: String) -> Bool {
        let base = ShellSlotID.base(widget)
        return base == "apple-menu" || base == "privacy"
    }

    func priorityRanks() -> [String: Int] {
        Self.priorityRanks(priority, leading, center, trailing)
    }

    static func priorityRanks(
        _ priority: [String], _ leading: [String], _ center: [String], _ trailing: [String]
    ) -> [String: Int] {
        var ranks: [String: Int] = [:]
        ranks.reserveCapacity(priority.count + leading.count + center.count + trailing.count)
        func rank(_ name: String) {
            if ranks[name] == nil { ranks[name] = showsIndicators(name) ? .min : ranks.count }
        }
        priority.forEach(rank)
        for depth in 0 ..< max(leading.count, trailing.count) {
            if depth < leading.count { rank(leading[depth]) }
            if depth < trailing.count { rank(trailing[trailing.count - 1 - depth]) }
        }
        center.forEach(rank)
        return ranks
    }

    func priorityOrder(hiddenBarEnabled: Bool) -> [String] {
        var shown = leading + center + trailing
        if let hidden = hiddenBarWidget, hiddenBarOverride?.enabled ?? hiddenBarEnabled, !shown.contains(hidden) {
            shown.append(hidden)
        }
        shown.removeAll(where: Self.showsIndicators)
        let ranks = priorityRanks()
        return shown.enumerated()
            .sorted { (ranks[$0.element] ?? .max, $0.offset) < (ranks[$1.element] ?? .max, $1.offset) }
            .map(\.element)
    }

    func priority(moving name: String, to index: Int, hiddenBarEnabled: Bool) -> [String]? {
        var order = priorityOrder(hiddenBarEnabled: hiddenBarEnabled)
        guard let from = order.firstIndex(of: name) else { return nil }
        order.remove(at: from)
        order.insert(name, at: min(max(0, from < index ? index - 1 : index), order.count))
        return order + priority.filter { !order.contains($0) }
    }

    func priority(shifting name: String, by delta: Int, hiddenBarEnabled: Bool) -> [String]? {
        var order = priorityOrder(hiddenBarEnabled: hiddenBarEnabled)
        guard let index = order.firstIndex(of: name), order.indices.contains(index + delta) else { return nil }
        order.swapAt(index, index + delta)
        return order + priority.filter { !order.contains($0) }
    }
}
