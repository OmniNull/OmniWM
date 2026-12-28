// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class DisplayArrangementNoticeController {
    static let surfaceId = "display-arrangement-notice"

    private let settings: SettingsStore
    private let ownedWindowRegistry: OwnedWindowRegistry
    private var panel: NSPanel?
    private(set) var desk: [DisplayPosition]?

    init(settings: SettingsStore, ownedWindowRegistry: OwnedWindowRegistry = .shared) {
        self.settings = settings
        self.ownedWindowRegistry = ownedWindowRegistry
    }

    isolated deinit {
        close()
    }

    func offer(for desk: [DisplayPosition]?) {
        let desk = desk.flatMap { settings.hasAnsweredDisplayArrangement(for: $0) ? nil : $0 }
        guard desk != self.desk else { return }
        close()
        guard let desk else { return }
        self.desk = desk
        show()
    }

    func fix() {
        close()
        settings.monitors.arrangesAutomatically = true
    }

    func dismiss() {
        if let desk { settings.answerDisplayArrangement(for: desk) }
        close()
    }

    func close() {
        desk = nil
        guard let panel else { return }
        ownedWindowRegistry.unregister(surfaceId: Self.surfaceId)
        panel.close()
        self.panel = nil
    }

    private func show() {
        let hostingView = NSHostingView(rootView: DisplayArrangementNoticeView(
            turnsMouseWarpOn: !settings.pointer.enabled,
            fix: { [weak self] in self?.fix() }, dismiss: { [weak self] in self?.dismiss() }
        ))
        let panel = NoticePanel(
            contentRect: CGRect(origin: .zero, size: hostingView.fittingSize), registry: ownedWindowRegistry,
            surfaceID: Self.surfaceId
        )
        panel.title = DisplayArrangementNoticeView.title
        panel.contentView = hostingView
        panel.showAtTopRight()
        self.panel = panel
    }
}

struct DisplayArrangementNoticeView: View {
    static let title = "Your displays share an edge"

    let turnsMouseWarpOn: Bool
    let fix: () -> Void
    let dismiss: () -> Void

    var message: String {
        let offer = "OmniWM hides windows that would stick out onto the display beside them, so you see empty space. It can keep your displays corner to corner while it runs. macOS puts them back when OmniWM quits."
        return turnsMouseWarpOn ? "\(offer) Mouse Warp comes with it, so the pointer still crosses between them." :
            offer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(Self.title, systemImage: "display.2")
                .font(.headline)
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Not Now", action: dismiss)
                    .buttonStyle(.bordered)
                Button("Fix It", action: fix)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 420, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
