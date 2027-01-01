// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct NewYearGreetingView: View {
    let greeting: NewYearGreeting
    let scale: CGFloat
    let animates: Bool
    let close: () -> Void

    private static let page = CGRect(x: 368, y: 58, width: 504, height: 686)
    private static let columns = 3
    private static let secondsPerRow = 1.1

    @Environment(\.colorScheme) private var colorScheme
    @State private var position = ScrollPosition(edge: .top)
    @State private var showsCredits = false
    @State private var art = SponsorArt()

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var ink: Color {
        Color(rgb: isDark ? 0xFFFAEB : 0x162D46)
    }

    private var accent: Color {
        Color(rgb: isDark ? 0xE9B65E : 0xBF3927)
    }

    var body: some View {
        GeometryReader { _ in
            picture
                .overlay(alignment: .topLeading) {
                    letter
                        .frame(width: Self.page.width * scale, height: Self.page.height * scale)
                        .offset(x: Self.page.minX * scale, y: Self.page.minY * scale)
                }
        }
        .foregroundStyle(ink)
        .ignoresSafeArea()
        .allowsWindowActivationEvents()
        .environment(\.appearsActive, true)
        .onExitCommand(perform: close)
    }

    private var picture: some View {
        art.image(NewYearGreeting.resource(isDark ? "dark" : "light"))
            .frame(
                width: NewYearGreetingController.pictureSize.width * scale,
                height: NewYearGreetingController.pictureSize.height * scale
            )
    }

    private var letter: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(greeting.title)
                .font(.custom("Baskerville-Bold", fixedSize: 44 * scale))
                .frame(maxWidth: .infinity)
                .padding(.bottom, 14 * scale)
            VStack(alignment: .leading, spacing: 10 * scale) {
                ForEach(greeting.paragraphs, id: \.self) { paragraph in
                    Text(paragraph).lineSpacing(3 * scale).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.custom("Georgia", fixedSize: 15 * scale))
            Text(greeting.signature)
                .font(.custom("SignPainter-HouseScript", fixedSize: 38 * scale))
                .foregroundStyle(accent)
                .padding(.vertical, 6 * scale)
            names
            footer
        }
    }

    private var names: some View {
        ScrollView {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10 * scale), count: Self.columns),
                spacing: 7 * scale
            ) {
                ForEach(greeting.names, id: \.self) { name in
                    Text(name).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .font(.system(size: 12.5 * scale))
            .padding(.vertical, 12 * scale)
        }
        .scrollPosition($position)
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                    .init(color: .black, location: 0.86), .init(color: .clear, location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .overlay(alignment: .top) { rule }
        .overlay(alignment: .bottom) { rule }
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentSize.height > $0.containerSize.height
        } action: { _, overflows in
            if overflows { rollNames() }
        }
    }

    private var rule: some View {
        Rectangle().fill(accent.opacity(0.35)).frame(height: 1)
    }

    private var footer: some View {
        Button(greeting.action, action: close)
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .tint(accent)
            .keyboardShortcut(.defaultAction)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                Button("Picture credits") { showsCredits = true }
                    .buttonStyle(.link)
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(ink.opacity(0.65))
                    .popover(isPresented: $showsCredits) { credits }
            }
            .padding(.top, 14 * scale)
    }

    private var credits: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(NewYearGreeting.pictureCredits, id: \.self) { Text($0) }
            }
            .font(.callout)
            .padding(16)
        }
        .frame(width: 380, height: 320)
    }

    private func rollNames() {
        guard animates else { return }
        let rows = Double(greeting.names.count) / Double(Self.columns)
        withAnimation(.linear(duration: rows * Self.secondsPerRow)) { position.scrollTo(edge: .bottom) }
    }
}
