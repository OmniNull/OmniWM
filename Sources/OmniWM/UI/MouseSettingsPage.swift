// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct MouseSettingsPage: View {
    let settings: SettingsStore
    let controller: WMController
    @Bindable var navigation: SettingsNavigationModel
    @Environment(\.colorScheme) private var colorScheme

    static let groups = [
        SettingsGroup(
            title: "Focus follows the mouse", icon: "cursorarrow.motionlines", tint: .purple, toggle: .mouseFocus,
            keys: [.mouseRaise, .mouseOnlyVisible, .mouseLock]
        ),
        SettingsGroup(
            title: "At the screen edge", icon: "arrow.right.to.line", tint: .coral,
            keys: [.mouseEdge, .mouseEdgeTime, .edgeMasks]
        ),
        SettingsGroup(
            title: "Moving and resizing", icon: "computermouse", tint: .blue,
            keys: [.mouseMove, .mouseResize, .groupDrag, .titleBarClick]
        )
    ]

    var body: some View {
        let context = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        SettingsPageFrame { _ in
            VStack(spacing: 16) {
                SettingsPointerPicture(
                    border: .from(settings: settings, isDark: colorScheme == .dark),
                    follows: settings.focus.followsMouse
                )
                .aspectRatio(1.3, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 16))
                Text(
                    settings.focus.followsMouse
                        ? "The window under the pointer is the one you type in." : "Click a window to type in it."
                )
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            }
        } list: {
            SettingsGroupList(
                groups: Self.groups, context: context, navigation: navigation, extra: { _ in EmptyView() },
                after: { group in
                    if group == Self.groups.first {
                        SettingsCodeCount(settings: settings, paths: [
                            ["focus"], ["gestures", "mouseMoveModifier"], ["gestures", "mouseResizeModifier"],
                            ["gestures", "dwindleGroupDragAcrossDisplays"], ["gestures", "titleBarDoubleClick"]
                        ])
                    }
                }
            )
        }
    }
}

struct SettingsPointerPicture: View {
    let border: BorderConfig
    let follows: Bool

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        ZStack {
            Canvas { context, size in
                context.drawBackdrop(ready ? .dusk : nil, in: CGRect(origin: .zero, size: size), radius: 0)
                let gap = size.width * 0.04
                let width = (size.width - 3 * gap) / 2
                for (index, artwork) in [SettingsDisplayPicture.Artwork.editor, .reader].enumerated() {
                    let frame = CGRect(
                        x: gap + CGFloat(index) * (width + gap), y: gap, width: width, height: size.height - 2 * gap
                    )
                    if index == (follows ? 1 : 0) { context.drawBorder(border, frame: frame, radius: 11) }
                    context.drawWindow(frame, radius: 11, artwork: artwork, ready: ready)
                }
            }
            GeometryReader { geometry in
                Image(nsImage: NSCursor.arrow.image)
                    .resizable()
                    .frame(width: 34, height: 34 * NSCursor.arrow.image.size.height / NSCursor.arrow.image.size.width)
                    .position(x: geometry.size.width * 0.74, y: geometry.size.height * 0.62)
            }
        }
        .accessibilityHidden(true)
    }
}
