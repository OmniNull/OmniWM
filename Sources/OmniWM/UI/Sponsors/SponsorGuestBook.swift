// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SponsorGuestBook: View {
    @Bindable var model: SponsorsModel
    let animation: Animation?
    let isSample: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    private static let edge: CGFloat = 28
    private static let columnWidth: CGFloat = 215
    private static let columnGap: CGFloat = 10
    private static let header: CGFloat = 91
    private static let top: CGFloat = 9
    fileprivate static let row: CGFloat = 44

    static let firstRow = CGRect(x: edge - 8, y: header + 1 + top, width: columnWidth, height: row)

    private static let sponsorsPage = URL(string: "https://github.com/sponsors/BarutSRB")!
    private static let blacksmithPage = URL(string: "https://www.blacksmith.sh/")!

    private var palette: SponsorPalette {
        .matching(colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, Self.edge).frame(height: Self.header)
            Divider().padding(.horizontal, Self.edge)
            names
            Divider().padding(.horizontal, Self.edge)
            footer.padding(.horizontal, Self.edge).frame(height: 67)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text("The guest book").font(.system(size: 26, weight: .bold)).tracking(-0.5)
                ViewThatFits(in: .horizontal) {
                    Text("\(model.people.count) sponsors, listed left to right in the order they joined.")
                    Text("\(model.people.count) sponsors, in the order they joined.")
                    Text("\(model.people.count) sponsors")
                }
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(spacing: 7) {
                search
                Text(hint).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            .frame(width: 263)
        }
        .lineLimit(1)
        .padding(.top, 16)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var hint: String {
        if !model.isSearching { return "Choose your name to read your letter." }
        return switch model.matches.count {
        case 0: "Nobody here has that name."
        case 1: "Press Escape to clear the search."
        default: "\(model.matches.count) matches. Press Return for the next one."
        }
    }

    private var search: some View {
        SettingsSearchBox(
            text: $model.query, prompt: "Name or GitHub username", move: { model.step($0) },
            emptyCommand: runWithoutSearch, isSample: isSample,
            open: { model.next() }
        )
        .frame(height: 34)
        .background(.quinary, in: .capsule)
        .overlay { Capsule().strokeBorder(.separator) }
    }

    private func runWithoutSearch(_ command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.moveLeft(_:)): model.move(by: -1)
        case #selector(NSResponder.moveRight(_:)): model.move(by: 1)
        case #selector(NSResponder.cancelOperation(_:)): model.clear()
        default: return false
        }
        return true
    }

    private var names: some View {
        GeometryReader { area in
            let inner = area.size.width - 2 * Self.edge
            let columns = max(1, Int((inner + Self.columnGap) / (Self.columnWidth + Self.columnGap)))
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: Self.columnGap), count: columns),
                        spacing: 3
                    ) {
                        ForEach(model.people) { person in
                            SponsorRow(
                                person: person, isChosen: model.chosen == person.id, palette: palette,
                                choose: { model.choose(person.id) }, open: { person.profile.map { openURL($0) } }
                            )
                            .id(person.id)
                        }
                    }
                    .padding(.horizontal, Self.edge - 8)
                    .padding(.vertical, Self.top)
                }
                .onChange(of: model.chosen) { _, chosen in
                    withAnimation(animation) { chosen.map { scroll.scrollTo($0) } }
                }
                .onChange(of: columns, initial: true) { _, columns in
                    model.columns = columns
                    model.chosen.map { scroll.scrollTo($0) }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button { openURL(Self.blacksmithPage) } label: {
                HStack(spacing: 12) {
                    model.art.image("blacksmith").frame(width: 34, height: 34).clipShape(.rect(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Blacksmith").font(.system(size: 15, weight: .semibold))
                            arrow
                        }
                        ViewThatFits(in: .horizontal) {
                            Text("Provides our Mac and Linux build machines.")
                            Text("Mac and Linux build machines")
                        }
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
                .contentShape(.rect)
            }
            .buttonStyle(SponsorButtonStyle())
            .layoutPriority(1)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                ask("Sponsor OmniWM on GitHub")
                ask("Sponsor OmniWM")
            }
        }
    }

    private func ask(_ title: String) -> some View {
        Button { openURL(Self.sponsorsPage) } label: {
            HStack(spacing: 9) {
                Image(systemName: "heart").foregroundStyle(palette.heart)
                Text(title)
                arrow
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(palette.ask)
            .fixedSize()
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(palette.askFill, in: .capsule)
            .overlay { Capsule().strokeBorder(palette.askEdge, lineWidth: 0.8) }
            .contentShape(.capsule)
        }
        .buttonStyle(SponsorButtonStyle())
        .help("Open the Sponsors page on GitHub")
    }

    private var arrow: some View {
        Image(systemName: "arrow.up.right").font(.system(size: 10.5, weight: .semibold)).opacity(0.7)
    }
}

private struct SponsorRow: View {
    let person: SponsorsModel.Person
    let isChosen: Bool
    let palette: SponsorPalette
    let choose: () -> Void
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            SponsorFace(person: person, size: 36)
                .overlay {
                    if isChosen { Circle().strokeBorder(palette.chosenEdge, lineWidth: 1.8).padding(-1.8) }
                }
            VStack(alignment: .leading, spacing: 1.5) {
                Text(person.title)
                    .font(.system(size: 14.5, weight: isChosen ? .bold : .medium))
                    .foregroundStyle(isChosen ? AnyShapeStyle(palette.rowInk) : AnyShapeStyle(.primary))
                if isChosen, person.profile != nil {
                    Button(action: open) {
                        HStack(spacing: 5) {
                            Text("@\(person.sponsor.login ?? "")")
                            Image(systemName: "arrow.up.right").font(.system(size: 9.5, weight: .semibold))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(SponsorButtonStyle())
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.rowHandle)
                    .help("Open \(person.title) on GitHub")
                } else if let handle = person.handle {
                    Text(handle).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if isChosen { Image(systemName: "heart.fill").font(.system(size: 13)).foregroundStyle(palette.rowInk) }
        }
        .padding(.horizontal, 8)
        .frame(height: SponsorGuestBook.row)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(
                    isChosen ? AnyShapeStyle(palette.rowFill) :
                        AnyShapeStyle(.quaternary.opacity(isHovered ? 0.5 : 0))
                )
        }
        .overlay { if isChosen { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.rowEdge) } }
        .contentShape(.rect(cornerRadius: 12))
        .onTapGesture(perform: choose)
        .onHover { isHovered = $0 }
    }
}
