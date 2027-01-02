// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum TrashEmptying {
    static let home = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash")
    static let unreadable = "OmniWM can’t read your Trash. It may need Full Disk Access in "
        + "System Settings > Privacy & Security."
    static let incomplete = "Some items in your Trash couldn’t be deleted."

    static func empty(_ trash: URL = home, status: (URL) -> stat? = Self.status) -> String? {
        let manager = FileManager.default
        guard let root = status(trash), root.st_mode & S_IFMT == S_IFDIR,
              root.st_dev == status(trash.deletingLastPathComponent())?.st_dev,
              let items = try? manager.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil)
        else { return unreadable }
        for item in items where status(item)?.st_dev == root.st_dev {
            try? manager.removeItem(at: item)
        }
        guard let left = try? manager.contentsOfDirectory(atPath: trash.path) else { return incomplete }
        return Set(left).isDisjoint(with: items.map(\.lastPathComponent)) ? nil : incomplete
    }

    static func status(of item: URL) -> stat? {
        var status = stat()
        return lstat(item.path, &status) == 0 ? status : nil
    }
}
