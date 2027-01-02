// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension ShellWidgetSurface {
    func updateTooltip(at point: CGPoint?) {
        let point = point.flatMap { visibleBounds?.contains($0) == false ? nil : $0 }
        let previewing = previewed.slot >= 0 && isPreviewing?() == true
        let target = previewing ? .none : element(at: point) { $0.help != 0 }
        defer { tooltipWithheld = previewing }
        guard target != tooltipTarget else { return }
        hideTooltip()
        tooltipTarget = target
        guard target.slot >= 0, let point else { return }
        let location = view.window.map { $0.convertPoint(toScreen: view.convert(point, to: nil)) } ?? point
        let timer = DispatchWorkItem { [weak self] in
            guard let self, tooltipTarget == target, layout.core.contains(target) else { return }
            tooltipTimer = nil
            showTooltip(layout.core.content(of: target).help, at: location, text: text)
        }
        tooltipTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.tooltipDelay, execute: timer)
    }

    func refreshTooltip(text: ShellTextStore) {
        guard tooltipTarget.slot >= 0 || tooltipWithheld else { return }
        updateTooltip(at: pointer)
        guard let shown = shownTooltip else { return }
        let help = layout.core.content(of: tooltipTarget).help
        if help != shown.help { showTooltip(help, at: shown.location, text: text) }
    }

    private func showTooltip(_ help: UInt32, at location: CGPoint, text: ShellTextStore?) {
        guard let label = text?.string(help), !label.isEmpty else {
            hideTooltip()
            return
        }
        shownTooltip = (help, location)
        onTooltip?(ShellTooltipEvent(text: label, location: location, level: view.window?.level ?? .popUpMenu))
    }

    func hideTooltip() {
        tooltipTimer?.cancel()
        tooltipTimer = nil
        tooltipWithheld = false
        shownTooltip = nil
        if tooltipTarget.slot >= 0 {
            tooltipTarget = .none
            onTooltip?(nil)
        }
    }

    private static var tooltipDelay: TimeInterval {
        let milliseconds = UserDefaults.standard.double(forKey: "NSInitialToolTipDelay")
        return milliseconds > 0 ? milliseconds / 1000 : 1
    }
}
