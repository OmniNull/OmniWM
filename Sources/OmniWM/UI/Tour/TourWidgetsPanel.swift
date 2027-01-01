// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourWidgetsPanel: View {
    private static let scale: CGFloat = 0.7
    private static let origin = CGPoint(
        x: TourWidgets.empty.x - width * scale / 2, y: TourWidgets.bar.height + BarEditView.gap * TourWidgets.unit
    )
    private static let width = BarEditView.size.width
    private static let header: CGFloat = 64
    private static let top: CGFloat = 112
    private static let margin: CGFloat = 18
    private static let spacing: CGFloat = 14
    private static let columns = 3
    private static let card = CGSize(
        width: (width - 2 * margin - spacing * CGFloat(columns - 1)) / CGFloat(columns), height: 80
    )
    private static let undo: CGFloat = 36
    private static let undoGap: CGFloat = 10
    private static let dimmed = 0.5
    static let names = ["bluetooth", "calendar", "media"]

    private static func onDesk(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
    }

    private static func cards(of content: TourWidgets.Content) -> [String] {
        (names + TourWidgets.names).filter { content.order.place(of: $0) == nil }
    }

    private static func place(_ index: Int) -> CGRect {
        CGRect(
            x: margin + CGFloat(index % columns) * (card.width + spacing),
            y: top + CGFloat(index / columns) * (card.height + spacing), width: card.width, height: card.height
        )
    }

    private static func gallery(of content: TourWidgets.Content) -> CGFloat {
        place(max(0, cards(of: content).count - 1)).maxY + spacing
    }

    static func frame(of content: TourWidgets.Content) -> CGRect {
        let height = header + gallery(of: content) + undoGap + undo
        return CGRect(origin: origin, size: CGSize(width: width * scale, height: height * scale))
    }

    static func plus(of name: String, in content: TourWidgets.Content) -> CGPoint {
        let place = place(cards(of: content).firstIndex(of: name) ?? 0)
        return onDesk(place.maxX - 3, header + place.minY + 3)
    }

    let content: TourWidgets.Content
    let change: ((TourWidgets.Content) -> Void)?

    private func button(
        _ action: @escaping (inout TourWidgets.Content) -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button {
            var next = content
            action(&next)
            change?(next)
        } label: { label() }.buttonStyle(.plain)
    }

    var body: some View {
        let height = Self.header + (content.lift == nil ? Self.gallery(of: content) : 0)
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(alignment: .leading, spacing: Self.undoGap) {
            VStack(spacing: 0) {
                header.padding(.horizontal, Self.margin).frame(height: Self.header)
                if content.lift == nil { gallery.transition(.opacity) }
            }
            .frame(width: Self.width, height: height, alignment: .top)
            .background(Color(red: 0.16, green: 0.16, blue: 0.19))
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.16)) }
            .geometryGroup()
            .shadow(color: .black.opacity(0.4), radius: 22, y: 8)
            if let undo = content.undo, content.lift == nil {
                button { $0.takeBack() } label: {
                    Label("Undo \(undo.name)", systemImage: "arrow.uturn.backward").fontWeight(.medium)
                        .padding(.horizontal, 15).frame(height: Self.undo)
                        .background(Color(red: 0.2, green: 0.2, blue: 0.24), in: .capsule)
                        .overlay { Capsule().strokeBorder(.white.opacity(0.16)) }
                        .contentShape(.capsule)
                }
                .id(undo.name)
                .transition(.opacity)
            }
        }
        .font(.system(size: 13))
        .fixedSize()
        .scaleEffect(Self.scale, anchor: .topLeading)
        .frame(width: 0, height: 0, alignment: .topLeading)
        .offset(x: Self.origin.x, y: Self.origin.y)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: content.lift.flatMap { BarEditor.icons[$0.name] } ?? "menubar.rectangle")
                .font(.system(size: 19, weight: .medium)).foregroundStyle(SettingsTint.blue.color).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(content.lift.map { ShellBarLayout.title(of: $0.name) } ?? "Edit Bar")
                    .font(.system(size: 15, weight: .semibold))
                Text(content.lift == nil ? "Default" : "Drop it on the bar where you want it.")
                    .font(.system(size: 11)).opacity(0.65)
            }
            Spacer(minLength: 12)
            if content.lift == nil {
                tab("Add Widget", icon: "plus", isSelected: true)
                tab("Styles", icon: "paintpalette").opacity(Self.dimmed)
                Image(systemName: "ellipsis").settingsHeaderButton().opacity(Self.dimmed)
                button { $0.isEditing = false } label: {
                    Text("Done").fontWeight(.medium).frame(width: 70, height: 34).background(.blue, in: .capsule)
                        .contentShape(.capsule)
                }
            }
        }
    }

    private func tab(_ title: String, icon: String, isSelected: Bool = false) -> some View {
        Label(title, systemImage: icon).fontWeight(.medium)
            .foregroundStyle(isSelected ? SettingsTint.blue.color : .white)
            .padding(.horizontal, 13).frame(height: 34)
            .background(isSelected ? .blue.opacity(0.24) : .white.opacity(0.09), in: .capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.1)) }
    }

    private var gallery: some View {
        ZStack(alignment: .topLeading) {
            Divider().padding(.horizontal, Self.margin)
            HStack(spacing: 10) {
                Text("Insert").fontWeight(.medium)
                HStack(spacing: 7) {
                    Image(systemName: "arrow.left.to.line")
                    Text(content.insertion)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .fontWeight(.medium).foregroundStyle(SettingsTint.blue.color)
                .padding(.horizontal, 12).frame(height: 30)
                .background(.blue.opacity(0.24), in: .capsule)
                Spacer(minLength: 0)
                Label("Find a widget", systemImage: "magnifyingglass").padding(.leading, 12)
                    .frame(width: 210, height: 32, alignment: .leading)
                    .background(.white.opacity(0.08), in: .capsule)
            }
            .opacity(Self.dimmed)
            .padding(.horizontal, Self.margin).offset(y: 15)
            HStack(spacing: 4) {
                ForEach(BarWidgetGallery.Shelf.allCases) { shelf in
                    Text(shelf.rawValue).fontWeight(.medium).opacity(shelf == .available ? 1 : Self.dimmed)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(.white.opacity(shelf == .available ? 0.13 : 0), in: .capsule)
                }
            }
            .padding(.horizontal, Self.margin).offset(y: 61)
            let cards = Self.cards(of: content)
            ForEach(cards, id: \.self) { name in
                button { $0.add(name) } label: { card(name) }
                    .placed(at: Self.place(cards.firstIndex(of: name) ?? 0)).transition(.opacity)
            }
        }
        .frame(width: Self.width, height: Self.gallery(of: content), alignment: .topLeading)
    }

    private func card(_ name: String) -> some View {
        let tint = SettingsTint(for: name)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: BarEditor.icons[name] ?? "").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(tint.color).frame(width: 18)
                Text(ShellBarLayout.title(of: name)).font(.system(size: 13, weight: .semibold))
            }
            TourWidget(name: name).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .settingsPanel(cornerRadius: 16, tint: tint)
        .overlay(alignment: .topTrailing) {
            Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                .frame(width: 22, height: 22).background(.blue, in: .circle).offset(x: 8, y: -8)
        }
        .contentShape(BarCardShape())
        .geometryGroup()
    }
}
