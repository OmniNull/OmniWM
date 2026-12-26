// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM

extension ShellWidgetSourceLoader {
    static func packageFiles(
        _ input: Input, components: [ShellComponentDescriptor] = []
    ) -> [(url: URL, path: String)] {
        var listing = ShellSourceListing()
        return packageFiles(input, components: components, sharing: &listing).map { ($0.file.url, $0.path) }
    }

    static func packageDirectories(_ input: Input, components: [ShellComponentDescriptor] = []) -> [URL] {
        var listing = ShellSourceListing()
        _ = packageFiles(input, components: components, sharing: &listing)
        return listing.paths.filter(\.hasDirectoryPath)
    }
}

extension ShellWidgetSourceLoader.Input {
    var libraries: [URL] {
        libraryPaths.filter {
            (try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }
}

extension ShellWidgetHost {
    func packageFiles(of sourceURL: URL) -> [(url: URL, path: String)] {
        let input = sourceInput(of: sourceURL, name: sourceURL.deletingLastPathComponent().lastPathComponent)
        return ShellWidgetSourceLoader.packageFiles(
            input, components: (try? input.resolveComponents())?.descriptors ?? []
        )
    }
}
