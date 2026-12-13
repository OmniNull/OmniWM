// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum WorkspaceBarWindowLevel: String, CaseIterable, Codable, Identifiable {
    case normal
    case floating
    case status
    case popup
    case screensaver

    static let overMenuBarHelp = "Over the menu bar, Normal or Floating lets the revealed macOS menu bar take clicks "
        + "while it shows. Status Bar and higher keep the bar on top, so it takes the clicks at the top edge. "
        + "Fill Left of Notch keeps the bar above the menu bar at every window level."

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .normal: "Normal"
        case .floating: "Floating"
        case .status: "Status Bar"
        case .popup: "Popup"
        case .screensaver: "Screen Saver"
        }
    }

    var nsWindowLevel: NSWindow.Level {
        switch self {
        case .normal: .normal
        case .floating: .floating
        case .status: .statusBar
        case .popup: .popUpMenu
        case .screensaver: .screenSaver
        }
    }
}

enum WorkspaceBarPosition: String, CaseIterable, Codable, Identifiable {
    case overlappingMenuBar
    case belowMenuBar
    case bottom
    case left
    case right

    var isVertical: Bool {
        self == .left || self == .right
    }

    var orientation: WorkspaceBarOrientation {
        isVertical ? .vertical : .horizontal
    }

    var usesNotch: Bool {
        self == .overlappingMenuBar || self == .belowMenuBar
    }

    var popupEdge: PopupAttachment.Edge {
        switch self {
        case .overlappingMenuBar,
             .belowMenuBar: .below
        case .bottom: .above
        case .left: .right
        case .right: .left
        }
    }

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .overlappingMenuBar: "Overlapping Menu Bar"
        case .belowMenuBar: "Below Menu Bar"
        case .bottom: "Bottom"
        case .left: "Left"
        case .right: "Right"
        }
    }
}

enum WorkspaceBarNotchMode: String, CaseIterable, Codable, Identifiable {
    case off
    case moveBelowMenuBar
    case rightOfNotch
    case splitActiveLeft
    case splitActiveRight
    case fillLeftOfNotch

    var id: String {
        rawValue
    }

    var isSplit: Bool {
        self == .splitActiveLeft || self == .splitActiveRight
    }

    static func effective(
        _ selected: @autoclosure () -> Self,
        position: WorkspaceBarPosition,
        fullWidth: Bool,
        fullWidthNotchMode: WorkspaceBarFullWidthNotchMode
    ) -> Self {
        if !position.usesNotch { return .off }
        if fullWidth { return fullWidthNotchMode == .moveBelowMenuBar ? .moveBelowMenuBar : .off }
        let mode = selected()
        return position == .belowMenuBar && mode == .fillLeftOfNotch ? .off : mode
    }

    var displayName: String {
        switch self {
        case .off: "Off"
        case .moveBelowMenuBar: "Move Below Menu Bar"
        case .rightOfNotch: "Right of Notch"
        case .splitActiveLeft: "Split — Active Left"
        case .splitActiveRight: "Split — Active Right"
        case .fillLeftOfNotch: "Fill Left of Notch"
        }
    }
}

enum WorkspaceBarFullWidthNotchMode: String, CaseIterable, Codable, Identifiable {
    case off
    case moveBelowMenuBar
    case rightOfNotch
    case leftOfNotch
    case splitAroundNotch

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .off: "Off"
        case .moveBelowMenuBar: "Move Below Menu Bar"
        case .rightOfNotch: "Right of Notch"
        case .leftOfNotch: "Left of Notch"
        case .splitAroundNotch: "Split Around Notch"
        }
    }
}

enum WorkspaceBarFillWidth: Codable, Equatable {
    case auto
    case points(Double)

    static let expectedValues = "Expected auto or a width in points greater than 0."

    var points: Double? {
        if case let .points(width) = self { return width }
        return nil
    }

    var displayName: String {
        points.map { "\($0.formatted()) pt" } ?? "Automatic"
    }

    init?(width: Double) {
        guard width.isFinite, width > 0 else { return nil }
        self = .points(width)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let width = try? container.decode(Double.self) {
            guard let value = Self(width: width) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: Self.expectedValues)
            }
            self = value
        } else if try container.decode(String.self) == "auto" {
            self = .auto
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: Self.expectedValues)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .auto: try container.encode("auto")
        case let .points(width): try container.encode(width)
        }
    }
}

extension WorkspaceBarFillWidth: SettingsWireVariants {
    static var settingsWireVariants: [SettingsWireVariant] {
        [.named("auto"), .sample(.number(1))]
    }
}
