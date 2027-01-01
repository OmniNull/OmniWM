// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension ShellAppRuntime {
    private static let failureInset: CGFloat = 20

    func note(missingPicture picture: ShellMissingPicture) {
        guard missingPictures.count < ShellWidgetProblems.limit, missingPictures.insert(picture.message).inserted
        else { return }
        Log.shell.notice("App \(self.definition.id): \(picture.message)")
    }

    func finishRender() {
        for slot in slots.values { showFailure(in: slot) }
        onRender?()
    }

    private func showFailure(in slot: Slot) {
        guard let failure = slot.failure, slot.surface.layout.core.liveCount <= 1 else {
            slot.failureLabel?.removeFromSuperview()
            slot.failureLabel = nil
            return
        }
        let text = "\(definition.title) stopped.\n\n\(failure.message)"
        if let label = slot.failureLabel {
            label.stringValue = text
            return
        }
        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = slot.surface.view.bounds.insetBy(dx: Self.failureInset, dy: Self.failureInset)
        label.autoresizingMask = [.width, .height]
        slot.surface.view.addSubview(label)
        slot.failureLabel = label
    }
}
