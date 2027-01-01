// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum OverviewControl: Equatable {
    case zoom(OverviewZoomStep)
    case workspace(WorkspaceDescriptor.ID)
    case newWorkspace(Monitor.ID)
    case move

    var isPlace: Bool {
        switch self {
        case .workspace,
             .newWorkspace: true
        case .move,
             .zoom: false
        }
    }
}

struct OverviewControls: Equatable {
    struct Item: Equatable {
        let control: OverviewControl
        let frame: CGRect
        let label: String
        var badge: String?
        var tint: Int?
        var detail = ""
        var isEnabled = true
    }

    static let empty = OverviewControls(bars: [], items: [])
    private static let everythingLabel = "Everything"
    private static let moveLabels = (label: "Move…", detail: "Command Return")
    private static let cancelLabels = (label: "Cancel", detail: "Escape")

    let bars: [CGRect]
    let items: [Item]

    func item(at point: CGPoint) -> Item? {
        items.first { $0.isEnabled && $0.frame.contains(point) }
    }
}

extension OverviewControls {
    @MainActor
    init(layout: OverviewLayout, isMoving: Bool = false) {
        var bars: [CGRect] = []
        var items = Self.zoomItems(layout)
        if let bar = Self.bar(around: items) {
            bars.append(bar)
            if let item = Self.moveItem(layout, isMoving: isMoving, before: bar.minX) {
                bars.append(item.frame)
                items.append(item)
            }
        }
        if !layout.showsEverything {
            let workspaces = Self.workspaceItems(layout)
            if let bar = Self.bar(around: workspaces) { bars.append(bar) }
            items += workspaces
        }
        self.init(bars: bars, items: items)
    }

    private static func bar(around items: [Item]) -> CGRect? {
        items.isEmpty ? nil : items.reduce(CGRect.null) { $0.union($1.frame) }
    }

    @MainActor
    private static func zoomItems(_ layout: OverviewLayout) -> [Item] {
        let metrics = layout.metrics
        let square = metrics.barItemHeight * 1.12
        let y = layout.searchBarFrame.minY
        var x = layout.viewportFrame.maxX - metrics.edge - square
        func item(_ step: OverviewZoomStep, _ label: String, width: CGFloat) -> Item {
            Item(
                control: .zoom(step), frame: CGRect(x: x, y: y, width: width, height: metrics.barItemHeight),
                label: label, isEnabled: step == .closer || !layout.showsEverything
            )
        }
        let closer = item(.closer, "+", width: square)
        let everythingWidth = OverviewLabelWidth.of(everythingLabel, size: metrics.titleFontSize * 1.12)
            + 30 * metrics.unit
        x -= everythingWidth
        let everything = item(.everything, everythingLabel, width: everythingWidth)
        x -= square
        return [item(.farther, "−", width: square), everything, closer]
    }

    @MainActor
    private static func moveItem(_ layout: OverviewLayout, isMoving: Bool, before end: CGFloat) -> Item? {
        let metrics = layout.metrics
        let words = isMoving ? cancelLabels : moveLabels
        let start = layout.searchBarFrame.maxX + 12 * metrics.unit
        let label = OverviewLabelWidth.of(words.label, size: metrics.titleFontSize * 1.12) + 34 * metrics.unit
        let detail = OverviewLabelWidth.of(words.detail, size: metrics.titleFontSize * 0.94) + 9 * metrics.unit
        let available = end - 12 * metrics.unit - start
        guard label <= available else { return nil }
        let showsDetail = label + detail <= available
        return Item(
            control: .move,
            frame: CGRect(
                x: start, y: layout.searchBarFrame.minY, width: label + (showsDetail ? detail : 0),
                height: metrics.barItemHeight
            ),
            label: words.label, detail: showsDetail ? words.detail : ""
        )
    }

    @MainActor
    private static func workspaceItems(_ layout: OverviewLayout) -> [Item] {
        let metrics = layout.metrics
        let start = layout.viewportFrame.minX + metrics.edge
        let available = layout.searchBarFrame.minX - metrics.gap - start
        let badge = 24 * metrics.unit
        let padding = 5.5 * metrics.unit
        func width(_ section: OverviewWorkspaceSection, named: Bool) -> CGFloat {
            let number = max(
                badge,
                OverviewLabelWidth.of(section.number, size: metrics.titleFontSize) + 12 * metrics.unit
            )
            let name = named && !section.name.isEmpty
                ? OverviewLabelWidth.of(section.name, size: metrics.titleFontSize * 1.12) + 16 * metrics.unit : 0
            return number + padding * 2 + name
        }
        let plus = layout.newWorkspaceTarget == nil ? 0 : badge + padding * 2
        let sections = layout.workspaceSections
        let named = sections.reduce(plus) { $0 + width($1, named: true) } <= available
        var x = start
        var items: [Item] = []
        for section in sections {
            let width = width(section, named: named)
            guard x + width + plus <= start + available else { break }
            items.append(Item(
                control: .workspace(section.workspaceId),
                frame: CGRect(
                    x: x, y: layout.searchBarFrame.minY, width: width, height: metrics.barItemHeight
                ),
                label: named ? section.name : "", badge: section.number, tint: section.tint
            ))
            x += width
        }
        if let target = layout.newWorkspaceTarget {
            items.append(Item(
                control: .newWorkspace(target.monitorId),
                frame: CGRect(x: x, y: layout.searchBarFrame.minY, width: plus, height: metrics.barItemHeight),
                label: "+"
            ))
        }
        return items
    }
}

@MainActor
enum OverviewLabelWidth {
    private struct Key: Hashable {
        let text: String
        let size: CGFloat
    }

    private static var known: [Key: CGFloat] = [:]

    static func of(_ text: String, size: CGFloat) -> CGFloat {
        let key = Key(text: text, size: size)
        if let width = known[key] { return width }
        let width = ceil((text as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold)
        ]).width)
        known[key] = width
        return width
    }

    static func forget() {
        known.removeAll()
    }
}
