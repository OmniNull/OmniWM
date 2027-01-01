// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum TourTarget: Equatable {
    case settings(SettingsDestination)
    case bar, store, sponsors

    @MainActor func open(_ controller: WMController) {
        switch self {
        case let .settings(destination):
            controller.settingsWindowController.show(
                settings: controller.settings, controller: controller, destination: destination
            )
        case .bar:
            let bars = controller.workspaceBarManager
            guard bars.canEditBar else { return Self.settings(.page(.init(section: .styles))).open(controller) }
            bars.editBar()
        case .store: controller.openCommunityWindow()
        case .sponsors: controller.openSponsorsWindow()
        }
    }
}

@MainActor
final class TourSession {
    let tour: TourModel
    private(set) var trial: TourTrial?
    private let controller: WMController
    private let monitor: @MainActor () -> Monitor?
    private let orderFront: @MainActor (NSWindow) -> Void
    private let showWindow: @MainActor (Bool) -> Void

    init(
        controller: WMController, isRequired: Bool = false, monitor: @escaping @MainActor () -> Monitor?,
        orderFront: @escaping @MainActor (NSWindow) -> Void, showWindow: @escaping @MainActor (Bool) -> Void,
        finish: @escaping @MainActor () -> Void
    ) {
        self.controller = controller
        self.monitor = monitor
        self.orderFront = orderFront
        self.showWindow = showWindow
        tour = TourModel(controller: controller, isRequired: isRequired, monitor: monitor, finish: finish)
    }

    var page: TourPage {
        TourPage(
            tour: tour, open: { [controller] in $0.open(controller) },
            canTry: { [controller] in TourTrial.isAvailable(for: $0, on: controller) },
            tryOut: { [weak self] in self?.tryOut($0) }
        )
    }

    func close() {
        tour.stop()
        trial?.close()
        trial = nil
    }

    func tryOut(_ part: TourPart) {
        guard trial == nil, let monitor = monitor() else { return }
        tour.stop()
        let trial = TourTrial(
            part: part, monitor: monitor, controller: controller, orderFront: orderFront
        ) { [weak self] in self?.comeBack(goesOn: $0) }
        self.trial = trial
        showWindow(false)
        trial.begin()
    }

    func comeBack(goesOn: Bool) {
        trial?.close()
        trial = nil
        showWindow(true)
        if goesOn { tour.next() } else { tour.play() }
    }
}
