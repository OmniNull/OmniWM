// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

enum WelcomeReason: Equatable {
    case firstRun, permissionsOnly, reopened
}

enum WelcomeStep: CaseIterable {
    case choose, quick, allow, focus, gap, width, read

    var isPractice: Bool {
        switch self {
        case .focus,
             .gap,
             .width: true
        case .choose,
             .quick,
             .allow,
             .read: false
        }
    }
}

struct WelcomePlan: Codable, Equatable {
    static let skipped = WelcomePlan(preset: nil, practices: false)

    var preset: WelcomePreset?
    var practices: Bool
}

@MainActor @Observable
final class WelcomeFlow {
    let reason: WelcomeReason
    let permissions: LaunchPermissionsModel
    let asksForPictures: Bool
    private(set) var step: WelcomeStep
    private(set) var obstacles: [WelcomeObstacle] = []
    private(set) var plan: WelcomePlan?
    private(set) var setup: WelcomeSetup?
    @ObservationIgnored private(set) var isStarting = false
    @ObservationIgnored private var origin: WelcomeStep
    @ObservationIgnored private let findObstacles: @MainActor () -> [WelcomeObstacle]
    @ObservationIgnored var start: (@MainActor () -> Void)?
    @ObservationIgnored var remember: (@MainActor (WelcomePlan?) -> Void)?
    @ObservationIgnored var finish: (@MainActor () -> Void)?
    @ObservationIgnored var stepChanged: (@MainActor (WelcomeStep) -> Void)?

    init(
        reason: WelcomeReason, permissions: LaunchPermissionsModel, plan: WelcomePlan? = nil,
        setup: WelcomeSetup? = nil, obstacles: @escaping @MainActor () -> [WelcomeObstacle] = WelcomeObstacle.current
    ) {
        self.reason = reason
        self.permissions = permissions
        self.plan = plan
        self.setup = setup
        findObstacles = obstacles
        asksForPictures = reason == .permissionsOnly && permissions.snapshot.requiredGranted
        origin = plan?.preset != nil && plan?.practices == false ? .quick : .choose
        step = reason == .permissionsOnly || plan != nil ? .allow : .choose
        look()
    }

    var isReadyToStart: Bool {
        reason == .firstRun && plan != nil && permissions.snapshot.requiredGranted && obstacles.isEmpty
    }

    var layout: WelcomeProfile? {
        if let plan { return plan.preset?.profile }
        guard let setup else { return nil }
        return setup.settings.workspaces.defaultLayoutType == .dwindle ? .tiling : .scrolling
    }

    var quickPreset: WelcomePreset {
        WelcomePreset(
            .tiling, animations: setup?.settings.animationsEnabled ?? true,
            replaceShortcuts: setup?.hasStandardShortcuts ?? true
        )
    }

    func choose(_ profile: WelcomeProfile) {
        proceed(with: WelcomePlan(preset: WelcomePreset(profile), practices: true))
    }

    func use(_ preset: WelcomePreset) {
        proceed(with: WelcomePlan(preset: preset, practices: false))
    }

    func skip() {
        proceed(with: .skipped)
    }

    func openQuickSetup() {
        go(to: .quick)
    }

    func back() {
        go(to: .choose)
    }

    func continueAfterPermissions() {
        guard step == .allow, !isStarting else { return }
        permissions.refresh()
        permissions.screenRecordingDeclined = !permissions.snapshot.screenRecordingGranted
        guard permissions.confirmStart() else { return }
        begin()
    }

    func permissionsChanged() {
        guard step == .allow, !isStarting else { return }
        look()
        let isComplete = asksForPictures ? permissions.snapshot.allGranted : permissions.snapshot.requiredGranted
        if isComplete, obstacles.isEmpty { continueAfterPermissions() }
    }

    func apply(to settings: SettingsStore) {
        let setup = setup ?? WelcomeSetup(settings: settings)
        self.setup = setup
        setup.dismissError()
        if let preset = plan?.preset, !setup.apply(preset) { plan = nil }
    }

    func proceedAfterStart() {
        isStarting = false
        remember = nil
        guard reason != .permissionsOnly, plan != .skipped else {
            finish?()
            return
        }
        guard let plan else {
            step = origin
            stepChanged?(origin)
            return
        }
        go(to: plan.practices ? .focus : .read)
    }

    func next() {
        switch step {
        case .focus: go(to: .gap)
        case .gap: go(to: .width)
        case .width: go(to: .read)
        case .read: finish?()
        case .choose,
             .quick,
             .allow: break
        }
    }

    func endPractice() {
        if step.isPractice { go(to: .read) }
    }

    func undoEverything() {
        guard setup?.undo() == true else { return }
        plan = nil
        go(to: .choose)
    }

    private func look() {
        permissions.refresh()
        obstacles = reason == .permissionsOnly ? [] : findObstacles()
    }

    private func proceed(with plan: WelcomePlan) {
        guard !isStarting else { return }
        if step == .choose || step == .quick { origin = step }
        self.plan = plan
        remember?(plan)
        look()
        guard permissions.snapshot.requiredGranted, obstacles.isEmpty else {
            go(to: .allow)
            return
        }
        begin()
    }

    private func begin() {
        if let start {
            self.start = nil
            isStarting = true
            start()
        } else if let setup {
            apply(to: setup.settings)
            proceedAfterStart()
        }
    }

    private func go(to next: WelcomeStep) {
        guard step != next else { return }
        step = next
        stepChanged?(next)
    }
}
