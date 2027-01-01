// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

enum WelcomeReason: Equatable {
    case firstRun, permissionsOnly, reopened
}

enum WelcomeStep: CaseIterable {
    case choose, quick, allow, extras, ready, focus, move, overview, tour, read, gap, width

    var isOnDesktop: Bool {
        switch self {
        case .focus,
             .move,
             .overview,
             .gap,
             .width: true
        case .choose,
             .quick,
             .allow,
             .extras,
             .ready,
             .tour,
             .read: false
        }
    }
}

struct WelcomePlan: Codable, Equatable {
    static let skipped = WelcomePlan(preset: nil, practices: false)

    var preset: WelcomePreset?
    var practices: Bool
    var shortcuts: WelcomeShortcuts?
    var isApplied: Bool?
    var hasPassedExtras: Bool?

    var isSkipped: Bool {
        preset == nil && !practices
    }
}

@MainActor @Observable
final class WelcomeFlow {
    let reason: WelcomeReason
    private(set) var step: WelcomeStep
    private(set) var stage: LaunchPermissionsModel.Stage
    private(set) var obstacles: [WelcomeObstacle] = []
    private(set) var plan: WelcomePlan?
    private(set) var setup: WelcomeSetup?
    @ObservationIgnored private(set) var isStarting = false
    @ObservationIgnored private var origin: WelcomeStep
    @ObservationIgnored private let permissions: LaunchPermissionsModel
    @ObservationIgnored private var hasPassedExtras: Bool
    @ObservationIgnored private let findObstacles: @MainActor () -> [WelcomeObstacle]
    @ObservationIgnored private let isNewSetup: Bool
    @ObservationIgnored var offersExtras: @MainActor () -> Bool = { true }
    @ObservationIgnored var start: (@MainActor () -> Void)?
    @ObservationIgnored var remember: (@MainActor (WelcomePlan?) -> Void)?
    @ObservationIgnored var finish: (@MainActor () -> Void)?
    @ObservationIgnored var stepChanged: (@MainActor (WelcomeStep) -> Void)?

    init(
        reason: WelcomeReason, permissions: LaunchPermissionsModel, plan: WelcomePlan? = nil,
        setup: WelcomeSetup? = nil, isNewSetup: Bool = false,
        obstacles: @escaping @MainActor () -> [WelcomeObstacle] = WelcomeObstacle.current
    ) {
        self.reason = reason
        self.permissions = permissions
        self.plan = plan
        self.setup = setup
        self.isNewSetup = isNewSetup
        findObstacles = obstacles
        stage = permissions.stage
        hasPassedExtras = plan?.hasPassedExtras == true
        origin = plan?.preset != nil && plan?.practices == false ? .quick : .choose
        step = reason == .permissionsOnly || plan != nil ? .allow : .choose
        look()
    }

    var mustLogOutFirst: Bool {
        obstacles.contains(.sharedSpaces)
    }

    var layout: WelcomeProfile? {
        if let plan { return plan.preset?.profile }
        guard let setup else { return nil }
        return setup.settings.workspaces.defaultLayoutType == .dwindle ? .tiling : .scrolling
    }

    var parts: [WelcomePart] {
        guard reason != .permissionsOnly else { return [] }
        guard plan?.isSkipped != true else { return [.choose, .permission] }
        return WelcomePart.allCases.filter { plan?.practices != false || $0 != .practice }
    }

    var practiceSteps: [WelcomeStep] {
        [.focus, .move] + (setup?.settings.overview.enabled == false ? [] : [.overview])
    }

    var quickPreset: WelcomePreset {
        WelcomePreset(.tiling, animations: setup?.settings.animationsEnabled ?? true)
    }

    var shortcuts: WelcomeShortcuts? {
        get { plan?.isApplied == true ? nil : plan?.shortcuts }
        set {
            plan?.shortcuts = newValue
            remember?(plan)
            permissionsChanged()
        }
    }

    private func startingShortcuts(for preset: WelcomePreset) -> WelcomeShortcuts? {
        var shortcuts: WelcomeShortcuts
        if let settings = setup?.settings {
            guard let set = settings.hotkeySet else { return nil }
            shortcuts = WelcomeShortcuts(isOn: settings.hotkeysEnabled, set: set)
        } else {
            guard isNewSetup else { return nil }
            shortcuts = WelcomeShortcuts()
        }
        if preset.usesLetters { shortcuts.set.directions = .vim }
        return shortcuts
    }

    func resume() {
        if step == .allow { step = nextStep() }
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

    func ask() {
        permissions.ask()
        permissionsChanged()
    }

    func openSettings() {
        permissions.openSettings()
    }

    func restart() {
        permissions.restart()
    }

    func arrangeWindows() {
        guard step == .ready, !isStarting else { return }
        look()
        let next = nextStep()
        if next == .ready, !mustLogOutFirst { begin() } else { show(next) }
    }

    func permissionsChanged() {
        guard step == .allow || step == .ready, !isStarting else { return }
        let shown = (stage, obstacles)
        look()
        let next = nextStep()
        if next == .ready, reason == .permissionsOnly { begin() }
        else if next != step || shown != (stage, obstacles) { show(next) }
    }

    func apply(to settings: SettingsStore) {
        if plan?.isApplied == true {
            setup = WelcomeSetup(settings: settings, change: settings.runtimeState.welcomeSetupChange)
            return
        }
        let setup = setup ?? WelcomeSetup(settings: settings)
        self.setup = setup
        setup.dismissError()
        guard let preset = plan?.preset else { return }
        guard setup.apply(preset, shortcuts: plan?.shortcuts) else {
            plan = nil
            return
        }
        guard reason == .firstRun else { return }
        settings.runtimeState.welcomeSetupChange = setup.change
        plan?.isApplied = true
        remember?(plan)
    }

    func proceedAfterStart() {
        isStarting = false
        remember?(nil)
        remember = nil
        guard plan?.isSkipped != true else {
            finish?()
            return
        }
        guard let plan else {
            step = origin
            stepChanged?(origin)
            return
        }
        go(to: plan.practices ? .focus : .tour)
    }

    func next() {
        switch step {
        case .focus,
             .move,
             .overview: go(to: practiceSteps.drop { $0 != step }.dropFirst().first ?? .tour)
        case .extras:
            hasPassedExtras = true
            plan?.hasPassedExtras = true
            remember?(plan)
            look()
            show(nextStep())
        case .tour,
             .gap,
             .width: go(to: .read)
        case .read: finish?()
        case .choose,
             .quick,
             .allow,
             .ready: break
        }
    }

    func endPractice() {
        if step.isOnDesktop { go(to: step == .gap || step == .width ? .read : .tour) }
    }

    func adjust(_ step: WelcomeStep) {
        guard self.step == .read else { return }
        go(to: step)
    }

    func undoSetup() {
        guard setup?.undo() == true else { return }
        plan = nil
        go(to: .choose)
    }

    private var showsExtras: Bool {
        !hasPassedExtras && reason != .permissionsOnly && plan?.isSkipped != true && offersExtras()
    }

    private func nextStep() -> WelcomeStep {
        guard permissions.snapshot.isComplete else { return .allow }
        return showsExtras ? .extras : .ready
    }

    private func look() {
        permissions.refresh()
        stage = permissions.stage
        obstacles = reason == .permissionsOnly ? [] : findObstacles().filter { obstacle in
            guard case .sameKeys = obstacle else { return true }
            return shortcuts.map { $0.isOn && $0.set.hold == .controlOption } == true
        }
    }

    private func proceed(with plan: WelcomePlan) {
        guard !isStarting else { return }
        if step == .choose || step == .quick { origin = step }
        self.plan = plan
        self.plan?.shortcuts = plan.preset.flatMap(startingShortcuts)
        if hasPassedExtras { self.plan?.hasPassedExtras = true }
        remember?(self.plan)
        look()
        let next = nextStep()
        if next == .ready, plan.isSkipped, obstacles.isEmpty { begin() } else { show(next) }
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
        if step != next { show(next) }
    }

    private func show(_ next: WelcomeStep) {
        step = next
        let stage = stage
        Log.welcome.notice("page: \(next), permission: \(stage)")
        stepChanged?(next)
    }
}
