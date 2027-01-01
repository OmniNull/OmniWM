// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

struct ShellPlacedPictures {
    struct Entry {
        let picture: ShellPicture
        let fade: ShellAnimation?
        var width = 0
        var height = 0

        func isDrawn(for width: Int, _ height: Int) -> Bool {
            self.width >= width && self.height >= height && self.width * height == self.height * width
        }
    }

    var slots: [Int32: Entry] = [:]
    var pending: [Int32] = []
}

extension ShellLayerScene {
    func applyPicture(_ slot: Int32, _ picture: ShellPicture?, preset: ShellAnimation?, animated: Bool) {
        guard let picture else {
            pictures.slots.removeValue(forKey: slot)
            replaceContents(slot, nil, preset: preset, animated: animated)
            return
        }
        guard layers[slot] != nil else { return }
        pictures.slots[slot] = .init(picture: picture, fade: adoptAnimation(preset, slot, animated))
        pictures.pending.append(slot)
    }

    func flushPictures() {
        guard !pictures.pending.isEmpty else { return }
        defer { pictures.pending.removeAll(keepingCapacity: true) }
        for slot in pictures.pending {
            guard let entry = pictures.slots[slot], let bounds = layers[slot]?.bounds.size else { continue }
            let width = pixels(bounds.width)
            let height = pixels(bounds.height)
            guard width > 0, height > 0, !entry.isDrawn(for: width, height) else { continue }
            pictures.slots[slot]?.width = width
            pictures.slots[slot]?.height = height
            let image = ShellPictureStore.image(entry.picture, width: width, height: height, space: colorSpace)
            if image == nil { reportMissing(entry.picture) }
            setContents(slot, image, fade: entry.width == 0 ? entry.fade : nil)
        }
    }

    private func reportMissing(_ picture: ShellPicture) {
        guard let onMissingSymbol, case let .symbol(name, _) = picture.source, !name.isEmpty,
              NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil
        else { return }
        DispatchQueue.main.async { onMissingSymbol(name, picture.drawing) }
    }

    private func pixels(_ length: CGFloat) -> Int {
        length > 0 ? Int(min(length * scale, CGFloat(ShellPictureStore.sideLimit)).rounded()) : 0
    }
}
