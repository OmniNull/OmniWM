// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourStore: View {
    enum Item: String, CaseIterable {
        case nocturne = "Nocturne"
        case stocks = "Stocks"
        case weather = "Weather"
        case homebrew = "Homebrew"
        case radio = "Radio"

        fileprivate var place: CGRect {
            switch self {
            case .nocturne: CGRect(x: 16, y: 114, width: 332, height: 122)
            case .stocks: CGRect(x: 360, y: 114, width: 184, height: 122)
            case .weather: CGRect(x: 16, y: 248, width: 168, height: 122)
            case .homebrew: CGRect(x: 196, y: 248, width: 168, height: 122)
            case .radio: CGRect(x: 376, y: 248, width: 168, height: 122)
            }
        }

        fileprivate var colors: [Color] {
            switch self {
            case .nocturne: [.tourNight, Color(red: 0.03, green: 0.03, blue: 0.1)]
            case .stocks: [Color(red: 0.1, green: 0.22, blue: 0.16), Color(red: 0.05, green: 0.12, blue: 0.09)]
            case .weather: [.cyan, .blue]
            case .homebrew: [.orange, Color(red: 0.9, green: 0.4, blue: 0.15)]
            case .radio: [.purple, .indigo]
            }
        }
    }

    struct Content: Equatable {
        var picks: Set<Item> = []
        var used: Set<Item> = []
    }

    private static let frame = CGRect(x: 96, y: 28, width: 560, height: 386)
    private static let bar = CGRect(x: 16, y: 36, width: 528, height: 30)
    private static let caption = CGRect(x: 18, y: 74, width: 526, height: 30)
    private static let button: CGFloat = 104

    static let use = CGPoint(x: frame.minX + caption.maxX - button / 2, y: frame.minY + caption.midY)

    static func plus(of item: Item) -> CGPoint {
        CGPoint(x: frame.minX + item.place.maxX - 21, y: frame.minY + item.place.minY + 21)
    }

    let content: Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text("Community").font(.system(size: 12, weight: .semibold)).frame(width: Self.frame.width, height: 30)
            HStack(spacing: 6) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 9, height: 9) }
            }
            .padding(11)
            TourBar(items: content.picks.union(content.used)).placed(at: Self.bar)
            caption.placed(at: Self.caption)
            ForEach(Item.allCases, id: \.self) { block($0).placed(at: $0.place) }
        }
        .frame(width: Self.frame.width, height: Self.frame.height, alignment: .topLeading)
        .tourPanel(cornerRadius: 14)
        .offset(x: Self.frame.minX, y: Self.frame.minY)
    }

    private var caption: some View {
        HStack(spacing: 8) {
            Text(content.picks.isEmpty ? "Your bar now" : "A draft of your bar")
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
            Text(
                !content.picks.isEmpty ? "Nothing has changed yet." : content.used.isEmpty
                    ? "Click + on anything to see it here first." : "It’s on your bar."
            )
            .font(.system(size: 11.5)).opacity(0.65)
            Spacer(minLength: 0)
            if !content.picks.isEmpty {
                Text(content.picks.count == 1 ? "Use It" : "Use These \(content.picks.count)")
                    .font(.system(size: 12, weight: .semibold)).frame(width: Self.button, height: 25)
                    .background(.blue, in: .capsule)
            }
        }
    }

    private func block(_ item: Item) -> some View {
        let isPicked = content.picks.contains(item), isUsed = content.used.contains(item)
        return VStack(alignment: .leading, spacing: 3) {
            Text(item.rawValue).font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(item == .nocturne ? Color.tourMoon : .white)
            HStack(spacing: 4) {
                if isUsed { Image(systemName: "checkmark.circle.fill") }
                Text(item == .nocturne ? isUsed ? "In use" : "Style" : isUsed ? "On your bar" : "Widget")
            }
            .font(.system(size: 10.5, weight: .medium)).opacity(isUsed ? 1 : 0.7)
            Spacer(minLength: 0)
            picture(item)
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            .linearGradient(colors: item.colors, startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 18)
        )
        .overlay(alignment: .topTrailing) {
            if !isUsed {
                Image(systemName: isPicked ? "checkmark" : "plus").font(.system(size: 11, weight: .heavy))
                    .frame(width: 24, height: 24)
                    .background(isPicked ? AnyShapeStyle(.blue) : AnyShapeStyle(.white.opacity(0.24)), in: .circle)
                    .overlay { if isPicked { Circle().strokeBorder(.white, lineWidth: 2) } }
                    .padding(9)
            }
        }
    }

    @ViewBuilder private func picture(_ item: Item) -> some View {
        switch item {
        case .nocturne: TourBar(items: [.nocturne]).frame(height: 30)
        case .stocks:
            TourChart().stroke(.green, style: .init(lineWidth: 3, lineCap: .round, lineJoin: .round)).frame(height: 36)
        case .weather: big("sun.max.fill", "23°")
        case .homebrew: big("shippingbox.fill", "3")
        case .radio: big("radio.fill", "98.4")
        }
    }

    private func big(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 27))
            Text(text).font(.system(size: 27, weight: .semibold, design: .rounded))
        }
        .frame(maxWidth: .infinity)
    }
}

private struct TourBar: View {
    let items: Set<TourStore.Item>

    var body: some View {
        let isNight = items.contains(.nocturne)
        HStack(spacing: 7) {
            ForEach(["1", "2", "3"], id: \.self) { name in
                let isCurrent = name == "1"
                Text(name).foregroundStyle(isCurrent ? .black : .white)
                    .frame(width: isCurrent ? 42 : 30, height: 20)
                    .background(
                        !isCurrent ? .white.opacity(0.13) : isNight ? Color.tourMoon : .tourAccent,
                        in: .rect(cornerRadius: isNight ? 10 : 6)
                    )
            }
            Spacer(minLength: 0)
            if items.contains(.stocks) { TourStocks().transition(.scale.combined(with: .opacity)) }
            Text("16:42").foregroundStyle(isNight ? Color.tourMoon : .white)
        }
        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            .linearGradient(
                colors: isNight ? TourStore.Item.nocturne.colors : [.blue.opacity(0.5), .indigo.opacity(0.6)],
                startPoint: .leading, endPoint: .trailing
            ), in: .rect(cornerRadius: 10)
        )
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.16)) }
    }
}

struct TourStocks: View {
    var body: some View {
        HStack(spacing: 5) {
            TourChart().stroke(.green, lineWidth: 1.5).frame(width: 22, height: 9)
            Text("214.32").foregroundStyle(.green)
        }
        .padding(.trailing, 6)
    }
}

private struct TourChart: Shape {
    private static let heights: [CGFloat] = [0.2, 0.28, 0.16, 0.45, 0.38, 0.7, 0.62, 0.95]

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addLines(Self.heights.enumerated().map { index, height in
                CGPoint(
                    x: rect.minX + rect.width * CGFloat(index) / CGFloat(Self.heights.count - 1),
                    y: rect.maxY - rect.height * height
                )
            })
        }
    }
}
