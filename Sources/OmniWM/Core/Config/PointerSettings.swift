// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Foundation
import OmniWMIPC

enum MouseWarpAlignment: String, Codable, CaseIterable {
    case proportional
    case start
    case center
    case end

    var title: String {
        switch self {
        case .proportional: String(localized: "Proportionally")
        case .start: String(localized: "At Top or Left Edges")
        case .center: String(localized: "At Centers")
        case .end: String(localized: "At Bottom or Right Edges")
        }
    }
}

@MainActor @Observable
final class PointerSettings {
    private nonisolated static let defaults = SettingsExport.MouseWarp.defaults()
    @ObservationIgnored var onChange: (() -> Void)?

    var margin = PointerSettings.defaults.margin {
        didSet { onChange?() }
    }

    var enabled = PointerSettings.defaults.enabled {
        didSet { onChange?() }
    }

    var constrainToArrangement = PointerSettings.defaults.constrainToArrangement {
        didSet { onChange?() }
    }

    var crossingAlignment = PointerSettings.defaults.crossingAlignment {
        didSet { onChange?() }
    }

    var crossingAlignmentUntracked: MouseWarpAlignment {
        _crossingAlignment
    }

    func apply(_ values: SettingsExport.MouseWarp) {
        margin = values.margin
        enabled = values.enabled
        constrainToArrangement = values.constrainToArrangement
        crossingAlignment = values.crossingAlignment
    }

    func export() -> SettingsExport.MouseWarp {
        SettingsExport.MouseWarp(
            margin: margin,
            enabled: enabled,
            constrainToArrangement: constrainToArrangement,
            crossingAlignment: crossingAlignment
        )
    }
}
