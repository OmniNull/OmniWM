// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarPartPage<Picture: View, Rows: View, Footer: View>: View {
    let title: String
    let text: String
    let groups: [SettingsGroup]
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    let navigation: SettingsNavigationModel
    @ViewBuilder let picture: (CGFloat) -> Picture
    @ViewBuilder let rows: (SettingsGroup) -> Rows
    @ViewBuilder let footer: (SettingsGroup) -> Footer

    var body: some View {
        SettingsPageFrame { width in
            VStack(alignment: .leading, spacing: 16) {
                Button { navigation.selectTab(nil) } label: {
                    Label("Bar", systemImage: "chevron.left").fontWeight(.medium)
                        .foregroundStyle(SettingsTint.blue.color).contentShape(.rect)
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.weight(.semibold))
                    Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                picture(width)
                Text("Part of the style \(desktop.configuration.styleTitle(desktop.styleInUse)).")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
        } list: {
            VStack(spacing: 14) {
                BarProblems(desktop: desktop)
                SettingsGroupList(
                    groups: groups, context: context, navigation: navigation, extra: rows, after: footer
                )
                .disabled(desktop.isSwitching)
            }
        }
        .task(id: desktop.configuration.revision) { await desktop.follow() }
        .onAppear { desktop.pauseWhileSwitching(navigation.undo) }
    }
}

struct BarPartLink: View {
    let title: String
    var value = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .frame(minHeight: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct BarPartPicture: View {
    let desktop: ShellDesktopEditor
    let config: ShellConfig
    let surface: ShellSettingsPreview.Surface
    let edge: ShellDrawerConfig.Edge
    let size: CGSize
    var zoom: CGFloat?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var problem: String?

    private var request: ShellSettingsPreview.Request {
        .init(
            config: config, surface: surface, style: ShellBarStyle(), scale: displayScale, dark: colorScheme == .dark,
            fullWidth: desktop.islandFullWidth, sourceGeneration: desktop.configuration.sourceGeneration
        )
    }

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        Canvas { context, size in
            context.drawBackdrop(ready ? .dusk : nil, in: CGRect(origin: .zero, size: size), radius: 0)
        }
        .overlay(alignment: edge.alignment) {
            if let image {
                let zoom = zoom ?? min(
                    1, size.width * 0.96 / (CGFloat(image.width) / displayScale),
                    size.height * 0.96 / (CGFloat(image.height) / displayScale)
                )
                Image(decorative: image, scale: displayScale / zoom).fixedSize()
            }
        }
        .overlay {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.callout).lineLimit(3).padding(10)
                    .background(.regularMaterial, in: .rect(cornerRadius: 10)).padding(12)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: 12))
        .animation(.snappy, value: edge)
        .task(id: request) {
            do {
                image = try await ShellSettingsPreview.cachedImage(for: request, slot: .init(id: "part"))
                problem = nil
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                problem = (error as? ShellScriptFailure)?.message ?? error.localizedDescription
            }
        }
    }
}

extension ShellDrawerConfig.Edge {
    var alignment: Alignment {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
}

extension ReorderDifference where ItemID: Equatable {
    func applied(to items: [ItemID]) -> [ItemID] {
        var rest = items.filter { !sources.contains($0) }
        let index = switch destination.position {
        case let .before(item): rest.firstIndex(of: item) ?? rest.count
        case .end: rest.count
        }
        rest.insert(contentsOf: items.filter(sources.contains), at: index)
        return rest
    }
}
