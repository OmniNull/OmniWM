// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourDesk: View {
    let scene: TourScene
    let ready: Bool
    var change: ((TourWidgets.Content) -> Void)?

    private var corner: CGFloat {
        scene.displays.count > 1 ? 10 : 0
    }

    private var isDimmed: Bool {
        if case .switcher(.place, _) = scene.panel { true } else { false }
    }

    private var ringed: TourScene.Window? {
        if case let .switcher(.place, window) = scene.panel { window } else { scene.focused }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.09, green: 0.09, blue: 0.12)
            ForEach(Array(scene.displays.enumerated()), id: \.offset) { _, display in
                Canvas { context, size in
                    context.drawBackdrop(ready ? .wallpaper : nil, in: CGRect(origin: .zero, size: size), radius: 0)
                }
                .clipShape(.rect(cornerRadius: corner))
                .placed(at: display.frame)
                .transition(.opacity)
                if display.bar == TourScene.menuBar {
                    TourMenuBar(display: display)
                        .clipShape(.rect(topLeadingRadius: corner, topTrailingRadius: corner))
                        .geometryGroup()
                        .placed(at: display.frame.divided(atDistance: display.bar, from: .minYEdge).slice)
                        .transition(.opacity)
                        .zIndex(2)
                }
            }
            ForEach(TourScene.Window.allCases.filter { scene.frames[$0] != nil }, id: \.self) { window in
                let frame = scene.frames[window] ?? .zero
                TourSample(window: window, size: frame.size, ready: ready)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10).inset(by: -2).stroke(Color.tourAccent, lineWidth: 2.5)
                            .opacity(ringed == window ? 1 : 0)
                    }
                    .brightness(scene.dimsOthers && ringed != window ? -0.3 : 0)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                    .geometryGroup()
                    .placed(at: frame)
                    .transition(.opacity)
                    .zIndex(ringed == window ? 2 : 0)
            }
            Color.black.opacity(isDimmed ? 0.5 : 0).zIndex(1)
            ForEach(Array(scene.tabs.enumerated()), id: \.offset) { _, tabs in
                VStack(spacing: 4) {
                    ForEach(0 ..< tabs.count, id: \.self) { index in
                        Capsule().fill(index == tabs.current ? Color.tourAccent : .white.opacity(0.45))
                    }
                }
                .placed(at: tabs.frame)
                .transition(.opacity)
                .zIndex(2)
            }
            panel.zIndex(3)
            if let caption = scene.caption {
                Text(caption).font(.system(size: 12.5, weight: .bold)).foregroundStyle(.black)
                    .padding(.horizontal, 14).frame(height: 28)
                    .background(Color.tourAccent, in: .capsule)
                    .frame(width: TourScene.size.width)
                    .offset(y: TourScene.size.height - 54)
                    .transition(.opacity)
                    .zIndex(4)
            }
            if let pointer = scene.pointer {
                cursor.offset(x: pointer.x, y: pointer.y).zIndex(5)
            }
        }
        .frame(width: TourScene.size.width, height: TourScene.size.height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.18)) }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var cursor: some View {
        if scene.isHolding {
            let hand = NSCursor.closedHand
            Image(nsImage: hand.image).offset(x: -hand.hotSpot.x, y: -hand.hotSpot.y)
        } else {
            Image(systemName: "cursorarrow").font(.system(size: 20, weight: .medium)).foregroundStyle(.black)
                .background {
                    Image(systemName: "cursorarrow").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                }
        }
    }

    @ViewBuilder private var panel: some View {
        switch scene.panel {
        case let .windows(query):
            centered(TourPalette(
                query: query, findsCommands: false, listsAll: scene.listsAll, searchesAll: scene.searchesAll,
                here: windowsInView
            ), top: 66)
        case let .commands(query):
            centered(TourPalette(
                query: query, findsCommands: true, listsAll: scene.listsAll, searchesAll: scene.searchesAll
            ), top: 66)
        case let .switcher(look, window):
            centered(TourSwitcher(look: look, chosen: window, ready: ready), top: look == .picture ? 142 : 126)
        case let .terminal(text, staysOnTop):
            TourTerminal(text: text, staysOnTop: staysOnTop).placed(at: scene.terminalFrame)
                .transition(entrance(of: scene.terminal.position))
        case let .menu(content):
            TourMenu(content: content).transition(.opacity.combined(with: .offset(y: -8)))
        case let .pins(content): TourPins(content: content).transition(.opacity)
        case let .widgets(content): TourWidgets(content: content, change: change).transition(.opacity)
        case let .store(content): TourStore(content: content).transition(.opacity)
        case let .sponsors(content): TourSponsors(content: content).transition(.opacity)
        case nil:
            EmptyView()
        }
    }

    private var windowsInView: Set<TourScene.Window> {
        Set(scene.frames.filter { $0.value.intersects(scene.displays[0].frame) }.keys)
    }

    private func entrance(of position: QuakeTerminalPosition) -> AnyTransition {
        switch position {
        case .top: .move(edge: .top)
        case .bottom: .move(edge: .bottom)
        case .left: .move(edge: .leading)
        case .right: .move(edge: .trailing)
        case .center: .opacity
        }
    }

    private func centered(_ panel: some View, top: CGFloat) -> some View {
        panel.frame(width: TourScene.size.width).offset(y: top)
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }
}

private struct TourMenuBar: View {
    let display: TourScene.Display

    var body: some View {
        let isNight = display.additions.contains(.nocturne)
        let current = isNight ? Color.tourMoon : .tourAccent
        HStack(spacing: 4) {
            ForEach(Array(display.workspaces.enumerated()), id: \.offset) { index, name in
                let isCurrent = index == display.current
                Text(name).lineLimit(1).padding(.horizontal, 7).frame(minWidth: 20, minHeight: 15)
                    .foregroundStyle(isCurrent ? .black : .white)
                    .background(isCurrent ? current : .white.opacity(0.18), in: .rect(cornerRadius: isNight ? 8 : 5))
            }
            Spacer(minLength: 0)
            if display.additions.contains(.stocks) {
                TourStocks().transition(.scale.combined(with: .opacity))
            }
            Text(.now, format: .dateTime.hour().minute()).foregroundStyle(isNight ? Color.tourMoon : .white)
            Image(nsImage: OmniWMBrandMark.statusItemImage(pointSize: 12)).renderingMode(.template)
        }
        .font(.system(size: 9.5, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isNight ? Color.tourNight : .black.opacity(0.32))
    }
}

extension View {
    func placed(at frame: CGRect) -> some View {
        self.frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
    }
}
