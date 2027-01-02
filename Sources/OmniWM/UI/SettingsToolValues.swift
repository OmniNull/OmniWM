// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlContext {
    func mouse(_ key: SettingsControlKey) -> SettingsControlValue {
        let focus = settings.focus
        let gestures = settings.gestures
        return switch key {
        case .mouseFocus: .toggle(focusFollowsMouse)
        case .mouseRaise: .toggle(everywhere(focus, \.raiseOnMouseFocus, field: .init(.focusRaiseOnMouseFocus)))
        case .mouseOnlyVisible:
            .toggle(everywhere(
                focus, \.followsMouseOnlyFullyVisible, field: .init(.focusFollowsMouseOnlyFullyVisible)
            ))
        case .mouseLock:
            .choices(everywhere(focus, \.lockModifier, field: .init(.focusLockModifier)), FocusLockModifier.allCases) {
                $0.localizedDisplayName
            }
        case .mouseEdge:
            .toggle(everywhere(focus, \.edgeNavigationEnabled, field: .init(.focusEdgeNavigationEnabled)))
        case .mouseEdgeTime:
            .number(
                everywhere(focus, \.edgeNavigationInterval, field: .init(.focusEdgeNavigationInterval)),
                SettingsNumberRange(
                    range: FocusSettings.edgeNavigationIntervalRange,
                    step: FocusSettings.edgeNavigationIntervalStep,
                    unit: "s"
                ),
                isActive: true
            )
        case .edgeMasks:
            .toggle(everywhere(focus, \.parkingEdgeMasksEnabled, field: .init(.focusParkingEdgeMasksEnabled)))
        case .mouseMove:
            .choices(
                everywhere(gestures, \.mouseMoveModifier, field: .init(.gesturesMouseMoveModifier)),
                ModifierChord.allCases
            ) { $0.localizedDisplayName }
        case .mouseResize:
            .choices(
                everywhere(gestures, \.mouseResizeModifier, field: .init(.gesturesMouseResizeModifier)),
                ModifierChord.allCases
            ) { $0.localizedDisplayName }
        case .groupDrag:
            .choices(
                everywhere(
                    gestures, \.dwindleGroupDragAcrossDisplays, field: .init(.gesturesDwindleGroupDragAcrossDisplays)
                ), DwindleGroupDrag.allCases
            ) { $0 == .group ? "The group" : "One window" }
        case .titleBarClick:
            .toggle(everywhere(gestures, \.titleBarDoubleClick, field: .init(.gesturesTitleBarDoubleClick)))
        default: .nothing
        }
    }

    func overview(_ key: SettingsControlKey) -> SettingsControlValue {
        let overview = settings.overview
        switch key {
        case .overviewOn:
            return .toggle(everywhere(
                read: { overview.enabled }, write: { controller.setOverviewEnabled($0) }, field: .init(.overviewEnabled)
            ))
        case .overviewZoom:
            return .number(
                shown(\.zoom, field: .init(.overviewZoom)).percent(),
                SettingsNumberRange(
                    range: OverviewSettings.zoomRange.lowerBound * 100 ... OverviewSettings.zoomRange.upperBound * 100,
                    step: 10, unit: "%"
                ), isActive: true
            )
        case .overviewInvert:
            return .toggle(everywhere(
                overview, \.invertScrollDirection, field: .init(.overviewInvertScrollDirection)
            ))
        case .overviewWheel:
            return .number(
                everywhere(overview, \.mouseScrollSpeed, field: .init(.overviewMouseScrollSpeed)).percent(),
                SettingsNumberRange(range: 5 ... 200, step: 5, unit: "%"), isActive: true
            )
        case .overviewButton:
            let taken = OverviewInputSettingsValidation.hotkeyMouseButtons(settings.hotkeyBindings)
            let free = OverviewInputSettingsValidation.mouseButtons.filter {
                $0 != settings.systemHyperTrigger.mouseButtonNumber && !taken.contains($0)
            }
            return .choices(everywhere(
                read: { overview.mouseButton }, write: { try? settings.setOverviewMouseButton($0) },
                field: .init(.overviewMouseButton)
            ), [Int64?.none] + free.map(Optional.some)) {
                $0.map { $0 == 2 ? "Middle" : "\($0)" } ?? "None"
            }
        case .overviewBackdrop:
            return .color(color(\.backdropColor, field: .init(.overviewBackdrop)))
        case .overviewNormal:
            return .color(color(\.normalBorderColor, field: .init(.overviewWindowBordersNormal)))
        case .overviewHovered:
            return .color(color(\.hoveredBorderColor, field: .init(.overviewWindowBordersHovered)))
        case .overviewMatch:
            return .toggle(shown(\.matchFocusBorder, field: .init(.overviewMatchFocusBorder)))
        case .overviewSelected:
            return .color(color(\.selectedBorderColor, field: .init(.overviewWindowBordersSelected)))
        default: return .nothing
        }
    }

    private func shown<Value: Equatable>(
        _ path: ReferenceWritableKeyPath<OverviewSettings, Value>, field: SettingsFieldMark
    ) -> SettingsField<Value> {
        everywhere(settings.overview, path, field: field) { controller.updateOverviewSettings() }
    }

    private func color(
        _ path: ReferenceWritableKeyPath<OverviewSettings, SettingsColor>, field: SettingsFieldMark
    ) -> SettingsColorValue {
        SettingsColorValue(
            field: shown(path, field: field).map(get: { $0 }, set: { if let next = $1 { $0 = next } }),
            inherited: settings.overview[keyPath: path]
        )
    }

    func switcher(_ key: SettingsControlKey) -> SettingsControlValue {
        let switcher = settings.windowSwitcher
        let apply = { controller.updateWindowSwitcherSettings() }
        let scopes: [WindowSwitcherShortcutScope] = [
            .activeWorkspace, .visibleWorkspaces, .allWorkspaces, .remembered, .disabled
        ]
        return switch key {
        case .switcherOn: .toggle(everywhere(switcher, \.enabled, field: .init(.windowSwitcherEnabled), apply: apply))
        case .switcherCommandTab:
            .choices(
                everywhere(switcher, \.commandTab, field: .init(.windowSwitcherCommandTab), apply: apply), scopes
            ) { $0.label }
        case .switcherOptionTab:
            .choices(
                everywhere(switcher, \.optionTab, field: .init(.windowSwitcherOptionTab), apply: apply), scopes
            ) { $0.label }
        case .switcherScope:
            .choices(
                everywhere(switcher, \.scope, field: .init(.windowSwitcherScope)),
                [WindowSwitcherScope.activeWorkspace, .visibleWorkspaces, .allWorkspaces]
            ) { $0.label }
        case .switcherLook:
            .choices(
                everywhere(switcher, \.look, field: .init(.windowSwitcherLook)), WindowSwitcherLook.allCases
            ) { $0.label }
        case .switcherOrder:
            .choices(
                everywhere(switcher, \.order, field: .init(.windowSwitcherOrder)),
                [WindowSwitcherOrder.omniLayout, .lastUsed]
            ) { $0 == .omniLayout ? "On screen" : "Last used" }
        case .switcherFooter:
            .toggle(everywhere(switcher, \.showFooter, field: .init(.windowSwitcherShowFooter)))
        default: .nothing
        }
    }

    func palette(_ key: SettingsControlKey) -> SettingsControlValue {
        let palette = settings.commandPalette
        return switch key {
        case .paletteExpanded:
            .toggle(everywhere(palette, \.openExpanded, field: .init(.commandPaletteOpenExpanded)))
        case .paletteUnified:
            .toggle(everywhere(palette, \.unifiedSearch, field: .init(.commandPaletteUnifiedSearch)))
        case .palettePasteOnEnter:
            .toggle(everywhere(palette, \.clipboardPasteOnEnter, field: .init(.commandPaletteClipboardPasteOnEnter)))
        default: .nothing
        }
    }

    func isAllowed(_ service: ShellBuiltInService) -> Bool {
        controller.workspaceBarManager.shellPermissions.snapshot.access(service) != .blocked
    }

    func general(_ key: SettingsControlKey) -> SettingsControlValue {
        switch key {
        case .tileSettings:
            .toggle(everywhere(settings, \.tileSettingsWindow, field: .init(.generalTileSettingsWindow)))
        case .updateChecks:
            .toggle(everywhere(settings, \.updateChecksEnabled, field: .init(.generalUpdateChecksEnabled)))
        case .weatherService:
            .toggle(everywhere(
                read: { settings.shellPermissions.decisions.services.weather && isAllowed(.weather) },
                write: { settings.shellPermissions.setServiceEnabled($0, service: .weather) },
                field: .init(.shellPermissionsServicesWeather)
            ))
        case .lyricsService:
            .toggle(everywhere(
                read: { settings.shellPermissions.decisions.services.lyrics && isAllowed(.lyrics) },
                write: { settings.shellPermissions.setServiceEnabled($0, service: .lyrics) },
                field: .init(.shellPermissionsServicesLyrics)
            ))
        case .externalClaims:
            .toggle(everywhere(settings, \.externalClaimsEnabled, field: .init(.generalExternalClaimsEnabled)))
        case .automation:
            .toggle(everywhere(settings, \.ipcEnabled, field: .init(.generalIpcEnabled)))
        default: .nothing
        }
    }

    var launcherExecutable: SettingsField<String> {
        everywhere(settings, \.launcher.program, field: .init(.launcherShellExecutable)).map(\.executable)
    }

    func programs(_ key: SettingsControlKey) -> SettingsControlValue {
        switch key {
        case .launcherShell:
            .choices(
                everywhere(settings, \.launcher.program, field: .init(.launcherShell, .launcherShellExecutable))
                    .map(get: \.shell, set: { $0 = .init(shell: $1, executable: "") }),
                LauncherShell.allCases.filter { $0 != .defaultShell }
            ) { $0.title }
        case .launcherTerminal:
            .choices(
                everywhere(settings, \.launcher.terminal, field: .init(.launcherTerminal)),
                LauncherTerminal.allCases.filter { $0 != .defaultTerminal && $0 != .background }
            ) { $0.title }
        case .terminalColors:
            .choices(
                everywhere(settings.appTheming, \.values.terminalColors, field: .init(.appThemingTerminalColors)),
                [AppThemeTerminalColors.palette, .standard]
            ) { $0 == .palette ? "From the palette" : "Familiar" }
        default: .nothing
        }
    }

    func quake(_ key: SettingsControlKey) -> SettingsControlValue {
        let quake = settings.quakeTerminal
        if let program = SettingsTerminalProgram.chosen(in: quake), program.fields[key] != nil {
            return terminal(key, of: program)
        }
        return switch key {
        case .quakeOn:
            .toggle(everywhere(quake, \.enabled, field: .init(.quakeTerminalEnabled)) {
                controller.setQuakeTerminalEnabled(quake.enabled)
            })
        case .quakeProvider:
            .choices(everywhere(quake, \.provider, field: .init(.quakeTerminalProvider)) {
                controller.setQuakeTerminalProvider(quake.provider)
            }, QuakeTerminalProvider.allCases) { $0.displayName }
        case .quakePosition:
            .choices(
                everywhere(quake, \.position, field: .init(.quakeTerminalPosition)), QuakeTerminalPosition.allCases
            ) { $0.localizedDisplayName }
        case .quakeDisplay:
            .choices(
                everywhere(quake, \.monitorMode, field: .init(.quakeTerminalMonitorMode)),
                QuakeTerminalMonitorMode.allCases
            ) { $0.label }
        case .quakeWidth:
            .number(
                everywhere(quake, \.widthPercent, field: .init(.quakeTerminalWidthPercent)), .share, isActive: true
            )
        case .quakeHeight:
            .number(
                everywhere(quake, \.heightPercent, field: .init(.quakeTerminalHeightPercent)), .share, isActive: true
            )
        default: quakeLook(key)
        }
    }

    private func quakeLook(_ key: SettingsControlKey) -> SettingsControlValue {
        let quake = settings.quakeTerminal
        return switch key {
        case .quakeEffect:
            .choices(everywhere(quake, \.backgroundEffect, field: .init(.quakeTerminalBackgroundEffect)) {
                controller.reloadQuakeTerminalBackgroundEffect()
            }, QuakeTerminalBackgroundEffect.allCases) { $0.label }
        case .quakeOpacity:
            .number(everywhere(quake, \.opacity, field: .init(.quakeTerminalOpacity)) {
                controller.reloadQuakeTerminalOpacity()
            }.percent(), .share, isActive: true)
        case .quakeBlur:
            .number(everywhere(quake, \.backgroundBlurRadius, field: .init(.quakeTerminalBackgroundBlurRadius)) {
                controller.reloadQuakeTerminalBackgroundBlur()
            }.number(), SettingsNumberRange(
                range: Double(QuakeTerminalAppearancePolicy.minimumBackgroundBlurRadius)
                    ... Double(QuakeTerminalAppearancePolicy.maximumBackgroundBlurRadius),
                step: 5, unit: "px"
            ), isActive: true)
        case .quakeTime:
            .number(
                everywhere(quake, \.animationDuration, field: .init(.quakeTerminalAnimationDuration)),
                SettingsNumberRange(range: 0 ... 1, step: 0.1, unit: "s"), isActive: true
            )
        case .quakeAutoHide: .toggle(everywhere(quake, \.autoHide, field: .init(.quakeTerminalAutoHide)))
        case .quakeOwnPlace,
             .quakeOwnOpacity:
            .toggle(everywhere(read: { true }, write: { _ in }, field: .init()))
        case .quakeDim:
            .number(
                everywhere(quake, \.foot.dim, field: .init(.quakeTerminalFootDim)).percent(),
                SettingsNumberRange(range: 0 ... 100, step: 5, unit: "%"), isActive: true
            )
        default: .nothing
        }
    }
}

extension LauncherConfiguration {
    fileprivate struct Program: Equatable {
        var shell: LauncherShell
        var executable: String
    }

    fileprivate var program: Program {
        get { Program(shell: shell, executable: shellExecutable) }
        set {
            shell = newValue.shell
            shellExecutable = newValue.executable
        }
    }
}

extension SettingsField where Value == Double {
    func percent() -> Self {
        map(get: { ($0 * 100).rounded() }, set: { $0 = $1 / 100 })
    }
}

extension WindowSwitcherShortcutScope {
    var label: String {
        switch self {
        case .activeWorkspace: "This workspace"
        case .visibleWorkspaces: "What’s on screen"
        case .allWorkspaces: "All workspaces"
        case .remembered: "What you chose last"
        case .disabled: "Off"
        }
    }
}

extension WindowSwitcherScope {
    var label: String {
        switch self {
        case .activeWorkspace: "This workspace"
        case .visibleWorkspaces: "What’s on screen"
        case .allWorkspaces: "All workspaces"
        }
    }
}

extension QuakeTerminalMonitorMode {
    var label: String {
        switch self {
        case .mouseCursor: "the pointer"
        case .focusedWindow: "the window you’re in"
        case .mainMonitor: "the menu bar"
        }
    }
}

extension QuakeTerminalBackgroundEffect {
    var label: String {
        switch self {
        case .standardBlur: "Blur"
        case .glassRegular: "Glass"
        case .glassClear: "Clear glass"
        }
    }
}
