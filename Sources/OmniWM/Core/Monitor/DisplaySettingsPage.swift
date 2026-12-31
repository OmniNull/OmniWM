// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum DisplaySettingsPage {
    static let bundleId = "com.apple.systempreferences"

    private static let names = names(in: URL(
        fileURLWithPath: "/System/Library/ExtensionKit/Extensions/DisplaysExt.appex/Contents/Resources/InfoPlist.loctable"
    ))

    static func isTitle(_ title: String) -> Bool {
        names.isEmpty || names.contains(title)
    }

    static func names(in translations: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: translations),
              let languages = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [] }
        return Set(languages.values.compactMap { ($0 as? [String: Any])?["CFBundleDisplayName"] as? String })
    }
}
