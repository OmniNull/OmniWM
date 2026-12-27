// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum TrashEmptying {
    static let unreadableTrash =
        "OmniWM could not read the Trash. Check OmniWM's file and folder access in "
        + "System Settings > Privacy & Security, then try again."
    static let remainingItems = "Some items in the Trash could not be removed."

    static func empty() -> String? {
        empty(in: FileManager.default.urls(for: .trashDirectory, in: .userDomainMask))
    }

    static func empty(in directories: [URL], fileManager: FileManager = .default) -> String? {
        var remaining = 0
        for directory in directories {
            let items = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            guard let items else { return unreadableTrash }
            for item in items where (try? fileManager.removeItem(at: item)) == nil {
                remaining += 1
            }
        }
        return remaining == 0 ? nil : remainingItems
    }
}
