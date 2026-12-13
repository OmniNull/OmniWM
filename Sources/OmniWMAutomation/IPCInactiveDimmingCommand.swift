// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

public enum IPCInactiveDimmingDirection: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case dark
    case light
}

public enum IPCInactiveDimmingStrength {
    public static let range: ClosedRange<Double> = 0 ... 1
}

public enum IPCInactiveDimmingCommandName: String, CaseIterable, Hashable, Sendable {
    case toggle = "toggle-inactive-dimming"
    case set = "set-inactive-dimming"
    case setDirection = "set-inactive-dimming-direction"
    case setStrength = "set-inactive-dimming-strength"
}

public enum IPCInactiveDimmingCommand: Equatable, Hashable, Sendable {
    case toggle
    case set(enabled: Bool)
    case setDirection(IPCInactiveDimmingDirection)
    case setStrength(Double)

    public var name: IPCInactiveDimmingCommandName {
        switch self {
        case .toggle: .toggle
        case .set: .set
        case .setDirection: .setDirection
        case .setStrength: .setStrength
        }
    }

    init(name: IPCInactiveDimmingCommandName, arguments: borrowing IPCCommandArgumentSource)
        throws(IPCCommandRequestConstructionError)
    {
        switch name {
        case .toggle:
            self = try arguments.requireNoArguments(.toggle)
        case .set:
            self = try .set(enabled: arguments.switchState())
        case .setDirection:
            self = try .setDirection(arguments.dimmingDirection())
        case .setStrength:
            self = try .setStrength(arguments.dimmingStrength())
        }
    }
}
