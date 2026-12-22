// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

// Shows an animated example beside the menu while a control row is highlighted.
@MainActor
final class StatusMenuControlExample {
    private static let hoverDelay = Duration.milliseconds(250)
    private static let gap: CGFloat = 6

    private let registry: OwnedWindowRegistry
    private let motionPolicy: MotionPolicy
    private var panel: NoticePanel?
    private var pendingShow: Task<Void, Never>?
    private(set) var control: StatusMenuControl?

    var frame: CGRect? {
        control == nil ? nil : panel?.frame
    }

    init(registry: OwnedWindowRegistry, motionPolicy: MotionPolicy) {
        self.registry = registry
        self.motionPolicy = motionPolicy
    }

    // Waits briefly before the first example, then follows the highlighted row without delay.
    func highlight(_ item: NSMenuItem?, in menu: NSMenu) {
        pendingShow?.cancel()
        guard let item, let highlighted = item.representedObject as? StatusMenuControl else {
            hide()
            return
        }
        guard control == nil else {
            show(highlighted, row: item.accessibilityFrame(), menu: menu.accessibilityFrame())
            return
        }
        pendingShow = Task { [weak self] in
            try? await Task.sleep(for: Self.hoverDelay)
            guard !Task.isCancelled else { return }
            self?.show(highlighted, row: item.accessibilityFrame(), menu: menu.accessibilityFrame())
        }
    }

    func show(_ control: StatusMenuControl, row: CGRect, menu: CGRect) {
        guard !row.isEmpty, !menu.isEmpty,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: menu.midX, y: menu.midY)) })
        else {
            hide()
            return
        }
        let isFirst = self.control == nil
        self.control = control
        let view = NSHostingView(rootView: StatusMenuControlExampleCard(
            control: control,
            animationsEnabled: motionPolicy.animationsEnabled
        ))
        let panel = panel ?? makePanel()
        panel.contentView = view
        panel.setFrame(
            Self.placement(size: view.fittingSize, row: row, menu: menu, visibleFrame: screen.visibleFrame),
            display: true
        )
        guard isFirst else { return }
        panel.alphaValue = motionPolicy.animationsEnabled ? 0 : 1
        panel.orderFrontRegardless()
        guard motionPolicy.animationsEnabled else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        pendingShow?.cancel()
        pendingShow = nil
        control = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    // Prefers the right side, where submenus open, and moves left when the screen edge is too close.
    static func placement(size: CGSize, row: CGRect, menu: CGRect, visibleFrame: CGRect) -> CGRect {
        let alignment = CGPoint(x: row.midX, y: row.midY)
        let right = PopupAttachment(sourceFrame: menu, edge: .right, alignment: alignment)
        let fitsRight = right.availableSize(in: visibleFrame, gap: gap).width >= size.width
        let attachment = fitsRight ? right : PopupAttachment(sourceFrame: menu, edge: .left, alignment: alignment)
        return attachment.frame(size: size, visibleFrame: visibleFrame, gap: gap)
    }

    private func makePanel() -> NoticePanel {
        let panel = NoticePanel(contentRect: .zero, registry: registry, surfaceID: "status-menu-control-example")
        panel.ignoresMouseEvents = true
        // The window shadow outlines the glass card in black, which the menu beside it does not have.
        panel.hasShadow = false
        self.panel = panel
        return panel
    }
}

struct StatusMenuControlExampleCard: View {
    let control: StatusMenuControl
    let animationsEnabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let illustration = try? LottieIllustration(resource: control.illustrationResource) {
                StatusMenuControlIllustration(illustration: illustration, animationsEnabled: animationsEnabled)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .padding(.bottom, 6)
            }
            Text(control.label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
            Text(control.explanation)
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 240)
        .omniGlassEffect(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct StatusMenuControlIllustration: View {
    private static let darkColors: [String: Color] = [
        "surface": Color(red: 0.26, green: 0.26, blue: 0.28),
        "desk": Color(red: 0.12, green: 0.13, blue: 0.15),
        "bezel": Color(red: 0.35, green: 0.36, blue: 0.38),
        "ink": Color(red: 0.92, green: 0.92, blue: 0.96)
    ]

    let illustration: LottieIllustration
    let animationsEnabled: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(paused: !animationsEnabled)) { timeline in
            Canvas { context, _ in
                illustration.draw(
                    in: context,
                    at: animationsEnabled
                        ? illustration.frame(after: timeline.date.timeIntervalSince(start))
                        : illustration.restFrame,
                    colors: colors
                )
            }
        }
        .frame(width: illustration.size.width, height: illustration.size.height)
    }

    // The files hold the light palette.
    private var colors: [String: Color] {
        var colors = colorScheme == .dark ? Self.darkColors : [:]
        colors["accent"] = Color(nsColor: .controlAccentColor)
        return colors
    }
}
