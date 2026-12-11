// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

struct ShellStatusItemSnapshot: Equatable, Sendable {
    let id: String
    let bundleID: String
    let ordinal: Int
    let appName: String
    let identifier: String
    let title: String
    let detail: String
    let mirrorImage: String?
    let mirrorWidth: Double
    let mirrorHeight: Double
    let running: Bool

    static func placeholder(bundle: String, name: String, running: Bool) -> ShellStatusItemSnapshot {
        ShellStatusItemSnapshot(
            id: "\(bundle)#0", bundleID: bundle, ordinal: 0, appName: name, identifier: "", title: "", detail: "",
            mirrorImage: nil, mirrorWidth: 0, mirrorHeight: 0, running: running
        )
    }
}

struct ShellStatusItemsData: Equatable, Sendable {
    var items: [ShellStatusItemSnapshot] = []

    func write(into writer: inout ShellValueWriter) {
        writer.map(1)
        writer.key("items")
        writer.array(items.count)
        for item in items {
            writer.map(11)
            writer.key("id")
            writer.string(item.id)
            writer.key("bundle")
            writer.string(item.bundleID)
            writer.key("ordinal")
            writer.number(Double(item.ordinal))
            writer.key("name")
            writer.string(item.appName)
            writer.key("identifier")
            writer.string(item.identifier)
            writer.key("title")
            writer.string(item.title)
            writer.key("detail")
            writer.string(item.detail)
            writer.key("image")
            if let image = item.mirrorImage {
                writer.string(image)
            } else {
                writer.null()
            }
            writer.key("w")
            writer.number(item.mirrorWidth)
            writer.key("h")
            writer.number(item.mirrorHeight)
            writer.key("running")
            writer.bool(item.running)
        }
    }
}
