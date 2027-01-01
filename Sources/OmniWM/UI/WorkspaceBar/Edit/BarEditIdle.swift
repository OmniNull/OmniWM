// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
struct BarEditIdle {
    struct Input: Equatable {
        let order: BarOrder
        let slots: [WorkspaceBarShellWidget]
        let missing: [String]
        let failures: [ShellWidgetFailure]
        let split: Bool
        let vertical: Bool
        let length: CGFloat
        let thickness: CGFloat
        let dark: Bool
        let revision: UInt64
        var textColor: SettingsColor?
    }

    private var previous: Input?
    private var result: [WorkspaceBarShellWidget] = []
    private(set) var views: [String: BarIdleWidget] = [:]

    func view(_ name: String, on slice: WorkspaceBarIslandSlice) -> BarIdleWidget? {
        guard let view = views[name], view.slice == slice else { return nil }
        return view
    }

    mutating func update(
        _ input: Input, make: (String, WorkspaceBarIslandSlice) -> BarIdleWidget
    ) -> [WorkspaceBarShellWidget] {
        if previous == input { return result }
        let reuse = previous?.revision == input.revision && previous?.dark == input.dark
            && previous?.textColor == input.textColor
        previous = input
        result = input.slots
        var next: [String: BarIdleWidget] = [:]
        let spacing = WorkspaceBarZoneLayout.slotSpacing
        var length = WorkspaceBarZoneLayout.edgeInset * 2 - spacing
        for slot in input.slots { length += slot.size.width + spacing }
        for lane in ShellLane.allCases {
            let slice: WorkspaceBarIslandSlice = input.split ? (lane == .trailing ? .secondary : .active) : .all
            for name in input.order[lane] {
                guard !input.slots.contains(where: { $0.id == name }),
                      !input.missing.contains(name),
                      !input.failures.contains(where: { $0.widget == name && $0.isError }) else { continue }
                let view = (reuse ? self.view(name, on: slice) : nil) ?? make(name, slice)
                next[name] = view
                length += view.width + spacing
            }
        }
        views = next
        guard !next.isEmpty else { return result }
        let compact = input.vertical || input.split || length > input.length
        for lane in ShellLane.allCases {
            for (index, name) in input.order[lane].enumerated() {
                guard let view = views[name] else { continue }
                let size = view.size(compact: compact, vertical: input.vertical, thickness: input.thickness)
                let after = input.order[lane].dropFirst(index + 1)
                let at = result.firstIndex { slot in
                    if slot.lane == lane { return after.contains(slot.id) }
                    return lane == .leading || slot.lane == .trailing
                } ?? result.endIndex
                let slot = WorkspaceBarShellWidget(
                    id: name, size: size, lane: lane, island: view.slice,
                    priority: Int.min + 2, stops: [input.vertical ? size.height : size.width]
                )
                result.insert(slot, at: at)
            }
        }
        return result
    }
}

extension BarEditLayer {
    func editingSlots(_ bar: DesiredBarSurface, host: ShellWidgetHost) -> [WorkspaceBarShellWidget] {
        let resolved = editor.desktop.settings.workspaceBar.resolved(for: bar.monitor)
        let geometry = WorkspaceBarGeometry.resolve(monitor: bar.monitor, resolved: resolved, isVisible: true)
        let frame = geometry.frame(fittingLength: bar.monitor.frame.width, monitor: bar.monitor, resolved: resolved)
        let barKey = ShellBarKey(monitor: monitor, island: .active)
        let split = host.bars[barKey] != nil
        let key = split ? barKey : ShellBarKey(monitor: monitor)
        let dark = resolved.solidBlackBackground || host.bars[key]?.style.dark == true
            || WorkspaceBarManager.isDark(NSApplication.shared.effectiveAppearance)
        let hasNotch = geometry.zones(frame: frame, monitor: bar.monitor, resolved: resolved)?.notch != nil
        let input = BarEditIdle.Input(
            order: BarOrder(host.config), slots: host.slots(for: monitor), missing: host.missingWidgets,
            failures: host.failures, split: split, vertical: bar.snapshot.orientation.isVertical,
            length: hasNotch ? 0 : frame.width, thickness: bar.snapshot.barHeight,
            dark: dark, revision: editor.desktop.configuration.revision, textColor: resolved.textColor
        )
        return idle.update(input) { [editor] name, island in
            let color = resolved.textColor.map {
                NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha)
            } ?? host.config.theme.resolvedColor(.foreground, dark: dark)
            return BarIdleWidget(
                title: editor.title(of: name),
                symbol: ShellSlotID.base(name) == "battery" ? "battery.0percent" : editor.icon(of: name),
                slice: island, ink: color
            )
        }
    }
}

final class BarIdleWidget: NSView {
    let slice: WorkspaceBarIslandSlice
    let explanation: NSString
    private let label: NSAttributedString
    private let icon: NSImage?
    private let ink: NSColor
    private static let compactLength: CGFloat = 36
    private static let textStart: CGFloat = 32
    let width: CGFloat

    init(title: String, symbol: String, slice: WorkspaceBarIslandSlice, ink: NSColor) {
        self.slice = slice
        self.ink = ink
        explanation = "\(title) is on the bar. Nothing to show right now." as NSString
        label = NSAttributedString(string: "\(title) · nothing to show", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: ink.withAlphaComponent(0.92)
        ])
        width = ceil(label.size().width) + Self.textStart + 9
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            .applying(.init(paletteColors: [ink]))
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)
        icon = image?.withSymbolConfiguration(config)
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder _: NSCoder) {
        nil
    }

    func size(compact: Bool, vertical: Bool, thickness: CGFloat) -> CGSize {
        let depth = min(26, thickness)
        if vertical { return CGSize(width: depth, height: Self.compactLength) }
        return CGSize(width: compact ? Self.compactLength : width, height: depth)
    }

    override func draw(_: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7)
        ink.withAlphaComponent(0.75).setStroke()
        shape.setLineDash([3, 2], count: 2, phase: 0)
        shape.stroke()
        let showsTitle = bounds.width >= width
        if let icon {
            let x = showsTitle ? Self.textStart / 2 : bounds.midX
            let origin = CGPoint(x: x - icon.size.width / 2, y: bounds.midY - icon.size.height / 2)
            icon.draw(in: CGRect(origin: origin, size: icon.size), from: .zero, operation: .sourceOver, fraction: 0.85)
        }
        if showsTitle {
            label.draw(at: CGPoint(x: Self.textStart, y: bounds.midY - label.size().height / 2))
        }
    }
}
