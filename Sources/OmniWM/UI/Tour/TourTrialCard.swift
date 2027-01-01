// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourTrialCard: View {
    static let size = CGSize(width: 780, height: 132)

    let trial: TourTrial

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(progress).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    Text(title).font(.system(size: 18, weight: .bold)).lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    if let shortcut = trial.shortcut {
                        TourKeys(shortcut: shortcut)
                    } else if trial.command != nil {
                        detail(
                            trial.display.controller.settings.hotkeysEnabled
                                ? "No shortcut assigned." : "Your shortcuts are off."
                        )
                    } else if trial.step == .done, trial.part != .terminal {
                        detail("Your windows stay where you left them.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 14) {
                    action.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    Button("Back to the Tour") { trial.finish(false) }
                        .buttonStyle(.link).font(.system(size: 13))
                }
                .fixedSize()
            }
            .padding(.horizontal, 24)
            .frame(width: Self.size.width, height: Self.size.height)
            .background(.background.opacity(0.96), in: .rect(cornerRadius: 26))
            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.quaternary) }
            .scaleEffect(
                min(proxy.size.width / Self.size.width, proxy.size.height / Self.size.height),
                anchor: .topLeading
            )
        }
        .environment(\.controlActiveState, .key)
        .onChange(of: trial.paletteVisible) { trial.refresh() }
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
    }

    @ViewBuilder private var action: some View {
        if trial.step == .done {
            Button("Next") { trial.finish(true) }
        } else if trial.step == .needWindow {
            Button("Open a Finder Window", action: trial.perform)
        } else if trial.command != nil, trial.part == .together || trial.shortcut == nil {
            Button("Do It for Me", action: trial.perform)
        }
    }

    private var progress: String {
        let count = trial.display.isScrolling ? 3 : 2
        let number = switch trial.step {
        case .join: "1 of \(count)"
        case .tabs: "2 of 3"
        case .separate: "\(count) of \(count)"
        case .grow,
             .showTerminal: "1 of 2"
        case .shrink,
             .hideTerminal,
             .bring: "2 of 2"
        case .openPalette: trial.hasAnotherWorkspaceWindow ? "1 of 2" : "1 of 1"
        default: ""
        }
        return number.isEmpty ? "Your turn" : "Your turn · \(number)"
    }

    private var title: String {
        switch trial.step {
        case .needWindow: "Open one more window to try this."
        case .focusHere: "Click a tiled window on this display."
        case .needColumns: "Switch to a workspace with Scrolling Columns."
        case .noRoom: "These windows won’t fit together. Try another pair."
        case let .join(direction):
            if trial.display.isScrolling {
                "Move this window into the \(trial.vertical ? "row" : "column") \(direction.place)."
            } else {
                "Make this window a tab of the window \(direction.place)."
            }
        case .tabs: "Show these windows as tabs."
        case let .separate(direction): "Move this tab out into a window \(direction.place)."
        case .grow: trial.vertical ? "Make this row taller." : "Make this column wider."
        case .shrink: trial.vertical ? "Now make it shorter." : "Now make it narrower."
        case .openPalette: "Open the command palette."
        case let .bring(example):
            if trial.display.controller.commandPaletteController.isUnifiedSearch {
                "Select \(example). Bring it beside yours with these keys."
            } else {
                "In Windows, select \(example). Bring it beside yours with these keys."
            }
        case .showTerminal: "Show the Quake terminal."
        case .hideTerminal: "Now hide the terminal."
        case .done: "That’s it."
        }
    }
}
