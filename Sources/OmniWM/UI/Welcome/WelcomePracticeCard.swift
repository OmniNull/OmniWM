// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomePracticeCard: View {
    static func size(of step: WelcomeStep) -> CGSize {
        CGSize(width: 780, height: step == .gap ? 216 : 116)
    }

    let model: WelcomePracticeModel
    let flow: WelcomeFlow

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 5) {
                    if let number { progress(number) }
                    Text(title).font(.system(size: 18, weight: .bold)).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if flow.step != .gap {
                    VStack(alignment: .trailing, spacing: 12) {
                        Button(number == nil ? "Back" : "End Practice", action: flow.endPractice)
                            .buttonStyle(.link).font(.system(size: 12))
                        action
                    }
                }
            }
            if flow.step == .gap {
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(WelcomeLook.allCases) { look in
                        WelcomeLookButton(look: look, isChosen: model.look == look) { model.use(look) }
                    }
                    Spacer(minLength: 12)
                    next("Done")
                }
            }
        }
        .padding(.horizontal, 24)
        .frame(width: Self.size(of: flow.step).width, height: Self.size(of: flow.step).height)
        .background(.background.opacity(0.96), in: .rect(cornerRadius: 26))
        .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.quaternary) }
        .environment(\.controlActiveState, .key)
    }

    private var number: Int? {
        flow.practiceSteps.firstIndex(of: flow.step).map { $0 + 1 }
    }

    private func progress(_ number: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(1 ... flow.practiceSteps.count, id: \.self) { index in
                Capsule().fill(index <= number ? AnyShapeStyle(SettingsTint.orange.color) : AnyShapeStyle(.quaternary))
                    .frame(width: 16, height: 4)
            }
            Text("\(number) of \(flow.practiceSteps.count)").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SettingsTint.orange.color).padding(.leading, 5)
        }
    }

    private var title: String {
        switch flow.step {
        case .focus:
            if model.reached != nil { "That’s it." }
            else if let neighbor = model.neighbor { "Switch to \(neighbor.name) \(neighbor.direction.place)." }
            else { "Open one more window to try this." }
        case .move:
            if model.hasMoved { "That’s it. The others made room." }
            else if let move = model.move { "Drag \(move.name) to the marked spot." }
            else { "Open one more window to try this." }
        case .overview: model.hasSeenOverview ? "That’s it. No window gets lost." : "See all your windows at once."
        case .gap: "Drag the gap until it feels right."
        default: "When one window is left, how wide should it be?"
        }
    }

    private var detail: String {
        if let problem = model.problem { return problem }
        let openOne = "Any app will do. OmniWM makes room for it by itself."
        switch flow.step {
        case .focus:
            if let reached = model.reached { return "You’re in \(reached) now." }
            guard let neighbor = model.neighbor else { return openOne }
            guard let shortcut = neighbor.shortcut else {
                return "Click the window. You can set a shortcut in Settings under Shortcuts."
            }
            return "Click the window or press \(shortcut)."
        case .move:
            if model.hasMoved { return "Press Escape while you drag, and everything goes back." }
            return model.move == nil ? openOne : "Take it by the top edge. A label says where it lands before you let go."
        case .overview:
            if model.hasSeenOverview { return "Every workspace is there, also the windows you can’t see right now." }
            guard let shortcut = model.display.shortcut(for: .presentation(.overview)) else {
                return model.display.controller.settings.hotkeysEnabled
                    ? "Give Overview a shortcut in Settings under Shortcuts."
                    : "Your shortcuts are off. Turn them on in Settings under Shortcuts."
            }
            return "Press \(shortcut). Click any window to go to it."
        case .gap:
            let place = model.display.isOneOfSeveral
                ? " The gap counts for \(model.monitor.name), a look for every display." : ""
            return (model.gapPlace == nil ? "Open a second window to see it, or start with a look."
                : "Or start with one of these looks.") + place
        default:
            let place = model.display.isOneOfSeveral ? "Only on \(model.monitor.name). " : ""
            return place + "Drag either edge. Your windows stay open while you try."
        }
    }

    @ViewBuilder private var action: some View {
        switch flow.step {
        case .focus:
            if model.reached != nil { next("Next") }
            else if model.neighbor == nil { next("Open a Finder Window", then: openFinder) }
            else { skip }
        case .move:
            if model.hasMoved { next("Next") }
            else if model.move == nil { next("Open a Finder Window", then: openFinder) }
            else { skip }
        case .overview:
            if model.hasSeenOverview { next("Next") } else { skip }
        default:
            next("Keep This Width") {
                model.keepWidth()
                flow.next()
            }
        }
    }

    private var skip: some View {
        Button("Skip This", action: flow.next).buttonBorderShape(.capsule).controlSize(.large)
    }

    private func next(_ title: String, then act: (() -> Void)? = nil) -> some View {
        Button(title, action: act ?? flow.next).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .controlSize(.large)
    }

    private func openFinder() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser)
    }
}

private struct WelcomeLookButton: View {
    let look: WelcomeLook
    let isChosen: Bool
    let choose: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 5) {
                Canvas { context, size in
                    let values = look.values
                    let bounds = CGRect(origin: .zero, size: size)
                    var backdrop = context
                    backdrop.drawBackdrop(.dusk, in: bounds, radius: 9)
                    let gap = 3 + values.gap / 4, half = (size.width - gap * 3) / 2
                    let left = CGRect(x: gap, y: gap, width: half, height: size.height - gap * 2)
                    let color = scheme == .dark ? values.darkColor ?? values.color : values.color
                    for (index, frame) in [left, left.offsetBy(dx: half + gap, dy: 0)].enumerated() {
                        let shape = Path(roundedRect: frame, cornerRadius: 4)
                        let shade = (scheme == .dark ? 0.17 : 0.97) * (index == 0 ? 1 : 1 - (values.dimming ?? 0))
                        context.fill(shape, with: .color(Color(white: shade)))
                        guard index == 0 else { continue }
                        var ring = context
                        if values.glow { ring.addFilter(.shadow(color: color.swiftUIColor, radius: 5)) }
                        ring.stroke(shape, with: .color(color.swiftUIColor), lineWidth: 1 + values.width / 2.5)
                    }
                }
                .frame(width: 96, height: 60)
                .clipShape(.rect(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(
                            isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary),
                            lineWidth: isChosen ? 2 : 1
                        )
                }
                Text(look.title).font(.system(size: 12, weight: isChosen ? .bold : .medium))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

extension Direction {
    fileprivate var place: String {
        switch self {
        case .left: "on the left"
        case .right: "on the right"
        case .up: "above"
        case .down: "below"
        }
    }
}
