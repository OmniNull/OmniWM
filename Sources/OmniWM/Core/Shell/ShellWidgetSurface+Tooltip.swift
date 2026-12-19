// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension ShellWidgetSurface {
    func updateTooltip(at point: CGPoint?) {
        let target = element(at: point) { $0.help != 0 }
        guard target != tooltipTarget else { return }
        hideTooltip()
        tooltipTarget = target
        guard target.slot >= 0, let point else { return }
        let location = view.window.map { $0.convertPoint(toScreen: view.convert(point, to: nil)) } ?? point
        let timer = DispatchWorkItem { [weak self] in
            guard let self, tooltipTarget == target, layout.core.contains(target) else { return }
            tooltipTimer = nil
            let text = layout.core.content(of: target).help
            guard text != 0 else {
                hideTooltip()
                return
            }
            showTooltip(ShellTooltipEvent(text: text, location: location))
        }
        tooltipTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.tooltipDelay, execute: timer)
    }

    func refreshTooltip() {
        guard let shown = shownTooltip else { return }
        let text = layout.core.contains(tooltipTarget) ? layout.core.content(of: tooltipTarget).help : 0
        if text == 0 {
            hideTooltip()
        } else if text != shown.text {
            showTooltip(ShellTooltipEvent(text: text, location: shown.location))
        }
    }

    private func showTooltip(_ event: ShellTooltipEvent) {
        shownTooltip = event
        onTooltip?(event)
    }

    func hideTooltip() {
        tooltipTimer?.cancel()
        tooltipTimer = nil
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
