// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct SettingsSearchBox: View {
    @Binding var text: String
    var prompt = "Find a setting"
    var place: SettingsDestination?
    var move: (Int) -> Void = { _ in }
    var emptyCommand: (Selector) -> Bool = { _ in false }
    var isSample = false
    let open: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            if isSample {
                Text(prompt).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                SettingsSearchInput(
                    text: $text, prompt: prompt, place: place, move: move, emptyCommand: emptyCommand, open: open
                )
            }
            if text.isEmpty {
                Text("⌘F").foregroundStyle(.tertiary)
            } else {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
    }
}

struct SettingsSearchInput: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let place: SettingsDestination?
    let move: (Int) -> Void
    let emptyCommand: (Selector) -> Bool
    let open: () -> Void

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "f" else { return super.performKeyEquivalent(with: event) }
            return window?.makeFirstResponder(self) ?? false
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var input: SettingsSearchInput

        init(_ input: SettingsSearchInput) {
            self.input = input
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            input.text = field.stringValue
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)): input.open()
            case #selector(NSResponder.moveDown(_:)): input.move(1)
            case #selector(NSResponder.moveUp(_:)): input.move(-1)
            case #selector(NSResponder.cancelOperation(_:)) where !input.text.isEmpty: input.text = ""
            default: return input.text.isEmpty && input.emptyCommand(command)
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> Field {
        let field = Field(string: text)
        field.delegate = context.coordinator
        field.placeholderString = prompt
        field.font = .preferredFont(forTextStyle: .body)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        let hasMoved = context.coordinator.input.place != place
        context.coordinator.input = self
        if hasMoved, field.currentEditor() != nil { field.window?.makeFirstResponder(nil) }
    }
}

struct SettingsSearchResults: View {
    let context: SettingsControlContext
    @Bindable var navigation: SettingsNavigationModel

    var body: some View {
        let results = navigation.searchResults
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(results.enumerated(), id: \.element.id) { index, result in
                        row(result, isSelected: index == navigation.searchSelection).id(index)
                    }
                }
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .padding(20)
            }
            .onChange(of: navigation.searchSelection) { _, index in proxy.scrollTo(index) }
        }
        .overlay {
            if results.isEmpty {
                ContentUnavailableView {
                    Label("No settings for “\(navigation.searchText)”", systemImage: "magnifyingglass")
                } description: {
                    Text("Try another word. To find a widget, right-click the bar and choose Edit Bar.")
                }
            }
        }
    }

    private func row(_ result: SettingsSearchEntry, isSelected: Bool) -> some View {
        Button { navigation.request(result.route) } label: {
            HStack(spacing: 12) {
                Image(systemName: result.route.section.icon).frame(width: 24).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.title)
                    let isUnused = result.isOnly(for: navigation.unusedLayout)
                    if !result.context.isEmpty {
                        Text(result.context + (isUnused ? " · No workspace uses it" : ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let key = result.control {
                    Text(context.control(key).value(of: key).summary).foregroundStyle(.secondary).lineLimit(1)
                }
                ForEach(result.keys.enumerated(), id: \.offset) { SettingsKeycap(symbol: $0.element, size: 24) }
                if isSelected { Image(systemName: "return").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.primary.opacity(isSelected ? 0.08 : 0), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
