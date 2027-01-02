// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation

extension SettingsExport {
    struct CommandPalette: Codable, Equatable {
        static let defaultSearchedModes: [CommandPaletteMode] = [.windows, .applications, .commands, .files]

        var disabledModes: [CommandPaletteMode] = []
        var unifiedSearch = true
        var searchedModes = CommandPalette.defaultSearchedModes
        var openExpanded = false
        var clipboardPasteOnEnter = false
    }
}

extension SettingsExport.CommandPalette {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        unifiedSearch = try container.decodeIfPresent(Bool.self, forKey: .unifiedSearch) ?? true
        func modes(_ key: CodingKeys, default fallback: [CommandPaletteMode]) throws -> [CommandPaletteMode] {
            guard let names = try container.decodeIfPresent([String].self, forKey: key) else { return fallback }
            return Self.firstOccurrenceOfEachMode(names.compactMap(CommandPaletteMode.init(rawValue:)))
        }
        disabledModes = try modes(.disabledModes, default: [])
        searchedModes = try modes(.searchedModes, default: Self.defaultSearchedModes)
        openExpanded = try container.decodeIfPresent(Bool.self, forKey: .openExpanded) ?? false
        clipboardPasteOnEnter = try container.decodeIfPresent(Bool.self, forKey: .clipboardPasteOnEnter) ?? false
    }

    static func firstOccurrenceOfEachMode(_ modes: [CommandPaletteMode]) -> [CommandPaletteMode] {
        guard modes.count > 1 else { return modes }
        var unique: [CommandPaletteMode] = []
        unique.reserveCapacity(min(modes.count, CommandPaletteMode.allCases.count))
        for mode in modes where !unique.contains(mode) {
            unique.append(mode)
        }
        return unique
    }
}

@MainActor @Observable
final class CommandPaletteSettings {
    private nonisolated static let defaults = SettingsExport.CommandPalette()
    @ObservationIgnored var onChange: (() -> Void)?

    var disabledModes = CommandPaletteSettings.defaults.disabledModes {
        didSet {
            let disabled = disabledModes
            let modes = CommandPaletteMode.allCases
            if disabled != oldValue, modes.contains(where: { disabled.contains($0) != oldValue.contains($0) }) {
                cachedEnabledModes = disabled.isEmpty ? modes : modes.filter { !disabled.contains($0) }
            }
            onChange?()
        }
    }

    @ObservationIgnored private var cachedEnabledModes = CommandPaletteMode.allCases

    var enabledModes: [CommandPaletteMode] {
        disabledModes.isEmpty ? CommandPaletteMode.allCases : cachedEnabledModes
    }

    func isModeEnabled(_ mode: CommandPaletteMode) -> Bool {
        !disabledModes.contains(mode)
    }

    var unifiedSearch = CommandPaletteSettings.defaults.unifiedSearch {
        didSet { onChange?() }
    }

    var searchedModes = CommandPaletteSettings.defaults.searchedModes {
        didSet { onChange?() }
    }

    var openExpanded = CommandPaletteSettings.defaults.openExpanded {
        didSet { onChange?() }
    }

    var clipboardPasteOnEnter = CommandPaletteSettings.defaults.clipboardPasteOnEnter {
        didSet { onChange?() }
    }

    var unifiedModes: [CommandPaletteMode]? {
        guard unifiedSearch else { return nil }
        let modes = searchedModes.filter(isModeEnabled)
        return modes.isEmpty && !searchedModes.isEmpty ? nil : modes
    }

    func export() -> SettingsExport.CommandPalette {
        SettingsExport.CommandPalette(
            disabledModes: disabledModes,
            unifiedSearch: unifiedSearch,
            searchedModes: searchedModes,
            openExpanded: openExpanded,
            clipboardPasteOnEnter: clipboardPasteOnEnter
        )
    }

    func apply(_ values: SettingsExport.CommandPalette) {
        disabledModes = SettingsExport.CommandPalette.firstOccurrenceOfEachMode(values.disabledModes)
        unifiedSearch = values.unifiedSearch
        searchedModes = SettingsExport.CommandPalette.firstOccurrenceOfEachMode(values.searchedModes)
        openExpanded = values.openExpanded
        clipboardPasteOnEnter = values.clipboardPasteOnEnter
    }

    func setMode(_ mode: CommandPaletteMode, searched: Bool) {
        if searched {
            guard !searchedModes.contains(mode) else { return }
            searchedModes.append(mode)
        } else {
            searchedModes.removeAll { $0 == mode }
        }
    }

    func moveSearchedMode(_ mode: CommandPaletteMode, by offset: Int) {
        guard let index = searchedModes.firstIndex(of: mode), searchedModes.indices.contains(index + offset) else {
            return
        }
        searchedModes.swapAt(index, index + offset)
    }

    @discardableResult
    func moveSearchedMode(_ mode: CommandPaletteMode, toPositionOf target: CommandPaletteMode) -> Bool {
        guard mode != target,
              let source = searchedModes.firstIndex(of: mode),
              let destination = searchedModes.firstIndex(of: target)
        else {
            return false
        }
        var modes = searchedModes
        modes.remove(at: source)
        modes.insert(mode, at: destination)
        searchedModes = modes
        return true
    }
}

extension SettingsExport.CommandPalette: SettingsWireNames {
    static var settingsWireNames: [String: [String]] {
        let names = CommandPaletteMode.allCases.map(\.rawValue)
        return [CodingKeys.disabledModes.stringValue: names, CodingKeys.searchedModes.stringValue: names]
    }
}
