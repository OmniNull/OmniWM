// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct SingleWindowFit: Equatable {
    enum Mode: String, CaseIterable, Identifiable, Equatable {
        case fill
        case custom
        case containerPrimarySpan
        case percentage

        var id: String {
            rawValue
        }

        var displayName: String {
            switch self {
            case .fill: "Full Screen"
            case .custom: "Custom (W:H)"
            case .containerPrimarySpan: "Container Primary Span"
            case .percentage: "Percentage"
            }
        }
    }

    var mode: Mode
    var width: Double
    var height: Double
    let percentage: Int

    init(
        mode: Mode = .fill,
        width: Double = SingleWindowFit.defaultWidth,
        height: Double = SingleWindowFit.defaultHeight,
        percentage: Int = 75
    ) {
        self.mode = mode
        self.width = width
        self.height = height
        self.percentage = percentage.clamped(to: Self.percentageRange)
    }

    static let defaultWidth: Double = 1920
    static let defaultHeight: Double = 1080
    static let percentageRange = 5 ... 100
    static let fullScreen = SingleWindowFit(mode: .fill)

    static let dwindleModes: [Mode] = [.fill, .custom]
    static let niriModes: [Mode] = [.fill, .custom, .containerPrimarySpan, .percentage]

    var hasValidCustomSize: Bool {
        width > 0 && height > 0 && width.isFinite && height.isFinite
    }

    var usesFullscreenLayoutFrame: Bool {
        mode == .fill || (mode == .custom && !hasValidCustomSize)
    }

    func frame(in workingFrame: CGRect, orientation: Monitor.Orientation = .horizontal) -> CGRect {
        switch mode {
        case .fill,
             .containerPrimarySpan:
            return workingFrame
        case .percentage:
            let margin = CGFloat(100 - percentage) / 200
            switch orientation {
            case .horizontal:
                return workingFrame.insetBy(dx: workingFrame.width * margin, dy: 0)
            case .vertical:
                return workingFrame.insetBy(dx: 0, dy: workingFrame.height * margin)
            }
        case .custom:
            guard hasValidCustomSize else { return workingFrame }
            let fittedWidth = min(CGFloat(width), workingFrame.width)
            let fittedHeight = min(CGFloat(height), workingFrame.height)
            return CGRect(
                x: workingFrame.minX + (workingFrame.width - fittedWidth) / 2,
                y: workingFrame.minY + (workingFrame.height - fittedHeight) / 2,
                width: fittedWidth,
                height: fittedHeight
            )
        }
    }
}

extension SingleWindowFit {
    var serialized: String {
        switch mode {
        case .fill: "fill"
        case .containerPrimarySpan: "container_primary_span"
        case .percentage: "\(percentage)%"
        case .custom: hasValidCustomSize ? "\(Self.format(width))x\(Self.format(height))" : "fill"
        }
    }

    init?(serialized raw: String) {
        let token = raw.trimmingCharacters(in: .whitespaces).lowercased()
        switch token {
        case "fill":
            self = .fullScreen
        case "container_primary_span":
            self = SingleWindowFit(mode: .containerPrimarySpan)
        case _ where token.hasSuffix("%"):
            let digits = token.dropLast()
            guard digits.allSatisfy(\.isNumber), let percent = Int(digits),
                  Self.percentageRange.contains(percent) else { return nil }
            self = SingleWindowFit(mode: .percentage, percentage: percent)
        default:
            guard token.contains("x"), let fit = Self.parseCustom(token) else { return nil }
            self = fit
        }
    }

    private static func parseCustom(_ token: String) -> SingleWindowFit? {
        let parts = token.split(separator: "x", maxSplits: 1)
        guard parts.count == 2,
              let width = Double(parts[0]), let height = Double(parts[1])
        else { return nil }
        let fit = SingleWindowFit(mode: .custom, width: width, height: height)
        return fit.hasValidCustomSize ? fit : nil
    }

    private static func format(_ value: Double) -> String {
        if let integer = Int(exactly: value) {
            return String(integer)
        }
        return String(value)
    }
}

extension SingleWindowFit: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        let section = decoder.codingPath.first?.stringValue
        let isDwindle = section == "dwindle" || section == "monitorDwindleOverrides"
        guard let fit = SingleWindowFit(serialized: raw), !(isDwindle && fit.mode == .percentage) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported singleWindowFit value \"\(raw)\""
            )
        }
        self = fit
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(serialized)
    }
}

extension SingleWindowFit: SettingsWireVariants {
    static var settingsWireVariants: [SettingsWireVariant] {
        [.sample(.string(fullScreen.serialized))]
    }
}
