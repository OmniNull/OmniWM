// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
struct ShellFailureBadge: View {
    static let slot = "omniwm/failures"
    static let priority = Int.min + 1
    static let size = NSHostingView(rootView: Icon()).fittingSize

    let failures: [ShellWidgetFailure]
    let open: (CGRect) -> Void

    var body: some View {
        GeometryReader { badge in
            Button { open(badge.frame(in: .global)) } label: { Icon() }
                .buttonStyle(.plain)
                .help(Text(verbatim: Self.text(failures)))
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private struct Icon: View {
        var body: some View {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 12))
        }
    }

    static func text(_ failures: [ShellWidgetFailure]) -> String {
        failures.map { "\($0.widget): \($0.message)" }.joined(separator: "\n\n")
    }
}
