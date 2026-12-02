// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

struct ConfigScriptWindowDestination: Equatable, Sendable {
    let target: WindowDisplayTarget
    let column: Int?
    let fromEdge: Bool

    private enum Field: String {
        case display
        case neighbor
        case fallbackNeighbor
        case of
        case fromEdge
        case column

        init?(_ field: omni_config_field) {
            if field.named("display") {
                self = .display
            } else if field.named("neighbor") {
                self = .neighbor
            } else if field.named("fallbackNeighbor") {
                self = .fallbackNeighbor
            } else if field.named("of") {
                self = .of
            } else if field.named("fromEdge") {
                self = .fromEdge
            } else if field.named("column") {
                self = .column
            } else {
                return nil
            }
        }
    }

    init(fields: UnsafeBufferPointer<omni_config_field>) throws(ConfigScriptError) {
        var display: Monitor.ID?
        var neighbor: Direction?
        var fallback: Direction?
        var source: Monitor.ID?
        var fromEdge: Bool?
        var column: Int?
        for field in fields {
            switch Field(field) {
            case .display: display = try Self.display(field, .display)
            case .of: source = try Self.display(field, .of)
            case .neighbor: neighbor = try Self.direction(field, .neighbor)
            case .fallbackNeighbor: fallback = try Self.direction(field, .fallbackNeighbor)
            case .fromEdge:
                guard field.kind == OMNI_CONFIG_BOOLEAN else { throw Self.wrongType(.fromEdge) }
                fromEdge = field.bool_value
            case .column:
                guard field.kind == OMNI_CONFIG_NUMBER else { throw Self.wrongType(.column) }
                guard field.number_value <= Double(OMNI_CONFIG_MAX_SAFE_INTEGER),
                      let value = Int(exactly: field.number_value), value >= 1
                else {
                    throw Self
                        .failure(
                            "column must be a whole number of at least 1 and at most \(OMNI_CONFIG_MAX_SAFE_INTEGER)."
                        )
                }
                column = value
            case nil:
                throw Self.failure("Unknown window destination field '\(field.nameText)'.")
            }
        }
        switch (display, neighbor) {
        case let (display?, nil):
            guard source == nil, fromEdge == nil, fallback == nil else {
                throw Self.failure("of, fromEdge and fallbackNeighbor need neighbor.")
            }
            target = .display(display)
        case let (nil, neighbor?):
            guard fromEdge != true || source != nil else { throw Self.failure("fromEdge needs of.") }
            target = .neighbor(neighbor, of: source, fallback: fallback)
        default:
            throw Self.failure("A window destination needs either display or neighbor.")
        }
        self.column = column
        self.fromEdge = fromEdge == true
    }

    private static func bytes(_ span: omni_config_span) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: span.data, count: span.length)
    }

    private static func text(_ field: omni_config_field, _ name: Field) throws(ConfigScriptError) -> String {
        guard field.kind == OMNI_CONFIG_STRING else { throw wrongType(name) }
        return String(decoding: bytes(field.string_value), as: UTF8.self)
    }

    private static func display(_ field: omni_config_field, _ name: Field) throws(ConfigScriptError) -> Monitor.ID {
        let text = try text(field, name)
        guard let id = UInt32(text), String(id) == text else {
            throw failure("\(name.rawValue) must be a display ID from monitors, such as \"69734208\".")
        }
        return Monitor.ID(displayId: id)
    }

    private static func direction(_ field: omni_config_field, _ name: Field) throws(ConfigScriptError) -> Direction {
        guard let direction = Direction(rawValue: try text(field, name)) else {
            throw failure("\(name.rawValue) must be \"left\", \"right\", \"up\" or \"down\".")
        }
        return direction
    }

    private static func wrongType(_ name: Field) -> ConfigScriptError {
        failure("Window destination field '\(name.rawValue)' has the wrong type.")
    }

    private static func failure(_ message: String) -> ConfigScriptError {
        ConfigScriptError(line: nil, message: message)
    }
}
