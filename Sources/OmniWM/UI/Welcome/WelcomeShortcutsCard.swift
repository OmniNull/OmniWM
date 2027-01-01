// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeShortcutsCard: View {
    static let height = 224.0

    @Binding var shortcuts: WelcomeShortcuts
    let legends: KeyboardLegends

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Toggle(isOn: $shortcuts.isOn) {
                Text("Keyboard shortcuts").font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            if shortcuts.isOn {
                HotkeySetPicker(set: Binding(get: { shortcuts.set }, set: { shortcuts.set = $0 ?? HotkeySet() }))
                example("Go to the window on the right", "focus.right")
                example("Move the window to the right", "move.right")
                Divider()
                Text("With 1 to 9 you go to a workspace. Add Shift to send the window there.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Text("You click and drag. Turn shortcuts on later in Settings under Shortcuts.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13))
        .padding(14)
        .settingsPanel(cornerRadius: 16)
    }

    private func example(_ title: String, _ id: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            WelcomeKeycaps(caps: shortcuts.set.printed(on: legends).trigger(for: id).caps)
        }
    }
}

struct WelcomeKeycaps: View {
    let caps: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(caps, id: \.self) { SettingsKeycap(symbol: $0, size: 27) }
        }
        .fixedSize()
    }
}

struct WelcomeAllShortcuts: View {
    struct Line {
        let ids: [String]
        let title: String
        var shifted: [String] = []
        var shiftedTitle = ""
    }

    private static let directions = ["left", "down", "up", "right"]
    private static let numbers = ActionCatalog.digitCodes.indices

    static let swaps = directions.map { "moveColumn.\($0)" }
    static let lines = [
        Line(
            ids: directions.map { "focus.\($0)" }, title: "Go to a window",
            shifted: directions.map { "move.\($0)" }, shiftedTitle: "Move it, or join two"
        ),
        Line(
            ids: numbers.map { "switchWorkspace.\($0)" }, title: "Go to a workspace",
            shifted: numbers.map { "moveToWorkspace.\($0)" }, shiftedTitle: "Send the window there"
        ),
        Line(ids: ["workspaceBackAndForth"], title: "Back to the last workspace"),
        Line(
            ids: ["toggleFullscreen"], title: "Full screen",
            shifted: ["toggleContainerFullPrimarySpan"], shiftedTitle: "Full width (Columns)"
        ),
        Line(
            ids: ["toggleColumnTabbed"], title: "Stack or tabs (Columns)",
            shifted: ["toggleWorkspaceLayout"], shiftedTitle: "Columns or Splits"
        ),
        Line(
            ids: ["cycleSizeForward"], title: "Next size",
            shifted: ["cycleSizeBackward"], shiftedTitle: "Previous size"
        ),
        Line(
            ids: ["resizeContainerPrimarySpan.shrink", "resizeContainerPrimarySpan.grow"], title: "Smaller, larger"
        ),
        Line(ids: ["balanceSizes"], title: "Balance sizes"),
        Line(
            ids: ["toggleFocusedWindowFloating"], title: "Float or tile",
            shifted: ["toggleFloatingFocus"], shiftedTitle: "To floating windows and back"
        ),
        Line(ids: ["openCommandPalette"], title: "Command Palette"),
        Line(ids: ["toggleOverview"], title: "Overview"),
        Line(ids: ["toggleQuakeTerminal"], title: "Terminal"),
        Line(ids: ["openMenuAnywhere"], title: "Menu of the app"),
        Line(ids: ["undo"], title: "Undo", shifted: ["redo"], shiftedTitle: "Redo")
    ]

    let set: HotkeySet

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Text("Hold \(set.hold.title) and press").gridCellColumns(2)
                    Text("With Shift")
                }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(Self.lines, id: \.title) { line in
                    GridRow {
                        caps(keys(line.ids))
                        Text(line.title).fixedSize()
                        Text(line.shiftedTitle).fixedSize()
                    }
                }
            }
            Divider()
            HStack(spacing: 14) {
                caps(set.trigger(for: Self.swaps[0]).caps.dropLast() + keys(Self.swaps))
                Text("Swap places")
            }
        }
        .font(.system(size: 13))
        .fixedSize()
        .padding(18)
    }

    private func keys(_ ids: [String]) -> [String] {
        let names = ids.compactMap { set.trigger(for: $0).caps.last }
        return names.count == Self.numbers.count ? ["\(names[0]) to \(names[names.count - 1])"] : names
    }

    private func caps(_ names: [String]) -> some View {
        HStack(spacing: 3) { ForEach(names, id: \.self) { SettingsKeycap(symbol: $0, size: 21) } }.fixedSize()
    }
}

struct WelcomeSteering: View {
    private static let pause: Duration = .milliseconds(1_700)
    private static let glide = Animation.spring(duration: 0.3, bounce: 0.1)

    let set: HotkeySet
    let way: WelcomeSampleDesktop.Way

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var isRight = false
    @State private var isPressed = false

    var body: some View {
        VStack(spacing: 12) {
            WelcomeSampleDesktop(way: way, hasOpened: true, ready: true)
                .overlay {
                    GeometryReader { proxy in
                        let frame = WelcomeSampleDesktop.frame(
                            of: isRight ? .calendar : way == .fit ? .story : .photo, way: way, hasOpened: true,
                            in: proxy.size
                        )
                        RoundedRectangle(cornerRadius: proxy.size.width * 0.013 + 2).inset(by: -2)
                            .stroke(Color.tourAccent, lineWidth: 3)
                            .placed(at: frame)
                    }
                }
            VStack(spacing: 9) {
                Text(isRight ? "Go to the window on the left" : "Go to the window on the right")
                    .font(.system(size: 13, weight: .semibold))
                WelcomeKeycaps(caps: set.trigger(for: isRight ? "focus.left" : "focus.right").caps)
                    .brightness(isPressed ? 0.35 : 0)
            }
            .foregroundStyle(.white)
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.62), in: .rect(cornerRadius: 12))
            .environment(\.colorScheme, .dark)
        }
        .task { await steer() }
    }

    private func steer() async {
        while !reducesMotion, !Task.isCancelled {
            do {
                try await Task.sleep(for: Self.pause)
                withAnimation(Self.glide) { isPressed = true }
                try await Task.sleep(for: Self.pause / 6)
                withAnimation(Self.glide) {
                    isRight.toggle()
                    isPressed = false
                }
            } catch { return }
        }
    }
}
