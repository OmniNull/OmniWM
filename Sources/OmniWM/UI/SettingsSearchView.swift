// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct SettingsSearchField: NSViewRepresentable {
    let navigation: SettingsNavigationModel
    let focusRequest: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(navigation: navigation)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        let prompt = "Search settings"
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.toolTip = "Search settings (⌘F)"
        field.controlSize = .large
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submit(_:))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != navigation.searchText {
            field.stringValue = navigation.searchText
        }
        if context.coordinator.lastFocusRequest != focusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            field.window?.makeFirstResponder(field)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        let navigation: SettingsNavigationModel
        var lastFocusRequest = 0

        init(navigation: SettingsNavigationModel) {
            self.navigation = navigation
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField {
                navigation.searchText = field.stringValue
            }
        }

        @objc func submit(_ field: NSSearchField) {
            navigation.searchText = field.stringValue
        }

        func control(_ control: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
            let hasQuery = !navigation.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard hasQuery else { return false }
            switch selector {
            case #selector(NSResponder.moveDown(_:)): navigation.moveSearchSelection(by: 1)
            case #selector(NSResponder.moveUp(_:)): navigation.moveSearchSelection(by: -1)
            case #selector(NSResponder.insertNewline(_:)):
                if SettingsSearchIndex.results(for: navigation.searchText).isEmpty { return true }
                navigation.openSelectedSearchResult()
                if navigation.searchText.isEmpty { control.abortEditing() }
            case #selector(NSResponder.cancelOperation(_:)):
                navigation.clearSearch()
                control.abortEditing()
            default: return false
            }
            return true
        }
    }
}

struct SettingsSearchResultsView: View {
    let navigation: SettingsNavigationModel

    var body: some View {
        let query = navigation.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = SettingsSearchIndex.results(for: query)
        let selectedID = navigation.selectedSearchResultID ?? results.first?.id
        let summary = results.count == 1 ? "1 setting matches “\(query)”" : "\(results.count) settings match “\(query)”"
        VStack(alignment: .leading, spacing: 0) {
            SettingsPaneHeading(title: "Search Results", subtitle: summary)
            if results.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(results) { result in
                                resultRow(result, isSelected: result.id == selectedID)
                                    .id(result.id)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 4)
                    }
                    .onChange(of: selectedID, initial: true) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
                HStack(spacing: 16) {
                    Text("↑ ↓ Select result")
                    Text("↩ Open setting")
                    Text("Esc Clear search")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func resultRow(_ result: SettingsSearchEntry, isSelected: Bool) -> some View {
        Button {
            navigation.openSearchResult(result)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: result.route.section.icon)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 34, height: 34)
                    .background(.quaternary, in: .rect(cornerRadius: 7))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.title).font(.headline)
                    Text(result.context).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Image(systemName: isSelected ? "return" : "chevron.forward")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? Color.accentColor.opacity(0.11) : Color(nsColor: .controlBackgroundColor))
                    .strokeBorder(isSelected ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: 1)
            }
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
