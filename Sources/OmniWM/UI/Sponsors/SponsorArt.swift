// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class SponsorArt {
    private var loaded: [String: NSImage] = [:]

    func image(_ name: String) -> Image {
        let art = loaded[name] ?? Self.file(name).flatMap(NSImage.init(contentsOf:)) ?? NSImage()
        loaded[name] = art
        return Image(nsImage: art).resizable().interpolation(.high)
    }

    static func file(_ name: String) -> URL? {
        ["heic", "png"].lazy.compactMap { Bundle.module.url(forResource: name, withExtension: $0) }.first
    }
}
