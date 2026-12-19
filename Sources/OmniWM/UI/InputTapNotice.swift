// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class InputTapNotice {
    private let registry: OwnedWindowRegistry
    private(set) var panel: NSPanel?
    private let surfaceID = "input-tap-notice"

    init(ownedWindowRegistry: OwnedWindowRegistry) {
        registry = ownedWindowRegistry
    }

    isolated deinit {
        close()
    }

    func update(_ failure: InputTapFailure?, controller: WMController) {
        guard let failure else {
            close()
            return
        }
        let show = panel == nil
        let panel = panel ?? NoticePanel(contentRect: .zero, registry: registry, surfaceID: surfaceID)
        self.panel = panel
        let view = InputTapNoticeView(
            failure: failure,
            retry: { [weak controller] in controller?.retryInputTaps() },
            diagnostics: { [weak controller, weak panel] in
                panel?.orderOut(nil)
                controller?.statusBarController?.openSettings(section: .diagnostics)
            },
            dismiss: { [weak panel] in panel?.orderOut(nil) }
        )
        let host = NSHostingView(rootView: view)
        panel.contentView = host
        if let screen = NSScreen.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main {
            panel.setFrame(
                SecureInputIndicatorController.panelFrame(size: host.fittingSize, visibleFrame: screen.visibleFrame),
                display: true
            )
        }
        if show { panel.orderFrontRegardless() }
    }

    private func close() {
        guard let panel else { return }
        registry.unregister(surfaceId: surfaceID)
        panel.close()
        self.panel = nil
    }
}

private struct InputTapNoticeView: View {
    let failure: InputTapFailure
    let retry: () -> Void
    let diagnostics: () -> Void
    let dismiss: () -> Void
    @State private var failedToRestart = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Some input features are unavailable", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                Spacer()
                Button("Close", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            Text(failure.message)
            Text(failedToRestart ? "Quit OmniWM and open it again." : failure.remediation)
                .foregroundStyle(.secondary)
            HStack {
                Button("Try Again", action: retry)
                Button("Diagnostics…", action: diagnostics)
                if let url = failure.missingPermission?.settingsURL {
                    Button("Open Settings") { NSWorkspace.shared.open(url) }
                } else {
                    Button("Restart OmniWM") {
                        do { try AppSelfUpdater().relaunch() } catch { failedToRestart = true }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 414, alignment: .leading)
        .omniGlassEffect(in: RoundedRectangle(cornerRadius: 12))
    }
}
