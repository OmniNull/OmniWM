// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityProgramNotice: View {
    let programs: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("Contains a program", systemImage: "apple.terminal").font(.callout).foregroundStyle(.orange)
            ForEach(programs, id: \.self) { Text("• \($0)").foregroundStyle(.secondary) }
            ForEach(ShellPackagePrograms.warnings, id: \.self) { Text($0).foregroundStyle(.secondary) }
        }
    }
}

struct CommunityProgramLabel: View {
    let programs: [String]?

    var body: some View {
        if let programs {
            if !programs.isEmpty {
                Label("Contains a program", systemImage: "apple.terminal").font(.caption).foregroundStyle(.orange)
            }
        } else {
            Label("Programs not checked", systemImage: "questionmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Community checks the files for programs before it installs them.")
        }
    }
}
