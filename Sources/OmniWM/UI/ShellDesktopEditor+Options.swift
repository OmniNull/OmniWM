// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellDesktopEditor {
    func beginOptionsDraft(_ widget: String) async {
        let key = ShellEditorDraft.Key.options(widget)
        let profile = selectedStyle
        guard drafts[key] == nil else { return }
        do {
            let options = ShellEditorDraft.Value.options(try await optionLayers(widget, profile: profile))
            try Task.checkCancellation()
            guard drafts[key] == nil, profile == selectedStyle else { return }
            setDraft(ShellEditorDraft(key: key, profile: profile, original: options, value: options))
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            problem = error.localizedDescription
        }
    }

    func optionLayers(_ widget: String, profile: String) async throws -> ShellEditorDraft.Options {
        let declared = schema(for: widget)?.options ?? [:]
        let layers = try await configuration.widgetLayers(widget, profile: profile)
        var personal: [String: ShellEditorDraft.OptionOverride] = [:]
        for (key, node) in layers.personal where declared[key] != nil {
            personal[key] = ShellComponentValue(node).map { .value($0) } ?? .unreadable
        }
        let inherited = layers.inherited.map { ShellWidgetSettingsModel.values(widget: widget, config: $0) } ?? [:]
        return .init(personal: personal, inherited: inherited.filter { declared[$0.key] != nil })
    }

    func stageOption(_ widget: String, key: String, value: ShellComponentValue) {
        let draftKey = ShellEditorDraft.Key.options(widget)
        guard case let .options(saved)? = drafts[draftKey]?.original,
              case var .options(staged)? = drafts[draftKey]?.value
        else { return }
        let value = ShellEditorDraft.Options.canonical(value)
        let implicit = staged.inherited[key] ?? schema(for: widget)?.options[key]?.defaultValue
        staged.personal[key] = value == implicit && saved.personal[key] != .value(value) ? nil : .value(value)
        updateDraft(draftKey, .options(staged))
    }

    func resetStagedOptions(_ widget: String) {
        let draftKey = ShellEditorDraft.Key.options(widget)
        guard case var .options(staged)? = drafts[draftKey]?.value else { return }
        staged.personal = [:]
        updateDraft(draftKey, .options(staged))
    }
}
