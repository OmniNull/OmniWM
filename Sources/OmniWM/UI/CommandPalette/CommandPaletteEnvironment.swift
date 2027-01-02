// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Carbon
import Observation

private final class CommandPaletteActionBox: @unchecked Sendable {
    let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
    }
}

@MainActor
enum CommandPaletteKeyboardLanguage {
    static func current() -> String {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages)
        else {
            return "en"
        }
        let languages = Unmanaged<CFArray>.fromOpaque(property).takeUnretainedValue() as? [String]
        return languages?.first ?? "en"
    }
}

@MainActor
struct CommandPaletteEnvironment {
    var confirmLauncherEntryRemoval: (
        LauncherEntry, Bool, NSWindow?, @escaping @MainActor (Bool) -> Void
    ) -> Void = {
        LauncherEntryRemovalPrompt.confirm($0, clearsShortcut: $1, from: $2, completion: $3)
    }

    var requestWindowMarkName: () -> String? = { CommandPaletteMarkNamePrompt.requestName() }
    var chooseWindowMarkNameToRemove: ([String]) -> String? = { markNames in
        CommandPaletteMarkRemovalPrompt.requestName(from: markNames)
    }

    var quickLook: (
        [URL], ShellDesktopSource, @escaping ShellDesktopPlatform.PresentationCompletion
    ) throws -> ShellDesktopPlatform.Presentation = { urls, source, completion in
        try ShellDesktopPlatform.appKit.quicklook(urls, 1, source, completion)
    }

    var frontmostApplication: () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }
    var captureFocusTarget: (NSRunningApplication) -> CommandPaletteFocusTarget = {
        CommandPaletteFocusSession.captureFocusTarget(for: $0)
    }

    var runningApplication: (pid_t) -> NSRunningApplication? = { NSRunningApplication(processIdentifier: $0) }
    var windowApplicationForPID: (pid_t) -> LauncherApplicationResult? = { pid in
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let url = app.bundleURL, url.isFileURL, url.pathExtension.lowercased() == "app" else { return nil }
        return LauncherApplicationResult(
            bundleURL: url, bundleIdentifier: app.bundleIdentifier,
            displayName: app.localizedName ?? url.deletingPathExtension().lastPathComponent
        )
    }

    var ownBundleIdentifier: () -> String? = { Bundle.main.bundleIdentifier }
    var ownProcessIdentifier: () -> pid_t = { NSRunningApplication.current.processIdentifier }
    var presentationShortcuts: (WMController) -> PresentationShortcuts = { $0.presentationShortcuts() }
    var fetchMenuItems: (pid_t) -> [MenuItemModel] = { MenuAnywhereFetcher().fetchMenuItemsSync(for: $0) }
    var applicationActivationNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter
    var performCommand: (WMController, HotkeyCommand) -> ExternalCommandResult = { controller, command in
        controller.commandHandler.performCommand(command)
    }

    var presentCommandFailure: (String) -> Void = { message in
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Command Palette"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    var restoreCommandFocus: ((CommandPaletteFocusTarget) -> Bool)?
    var navigateToWindow: @MainActor (WMController, WindowHandle) -> Void = { controller, handle in
        controller.navigateToCommandPaletteWindow(handle)
    }

    var submitApplicationSearch: (
        WMController,
        String,
        LauncherChip?,
        Int,
        @escaping @MainActor (Int, [LauncherSection<LauncherApplicationResult>], [LauncherChip]) -> Void
    ) -> Void = { controller, query, chip, generation, publish in
        CommandPaletteEnvironment.submitLiveApplicationSearch(
            controller: controller, query: query, chip: chip, generation: generation, publish: publish
        )
    }

    var stopApplicationSearch: () -> Void = {
        CommandPaletteEnvironment.stopLiveApplicationSearch()
    }

    var submitFileSearch: (
        WMController,
        String,
        LauncherChip?,
        Int,
        @escaping @MainActor (Int, [LauncherSection<LauncherFileResult>]) -> Void
    ) -> Void = { controller, query, chip, generation, publish in
        FileSearchEngine.shared.submit(
            query: query,
            chip: chip,
            generation: generation,
            personalization: FileSearchPersonalization(
                language: CommandPaletteKeyboardLanguage.current(),
                shortcutTarget: controller.settings.launcherShortcutTarget(for: query),
                launchesByTarget: controller.settings.launcherLaunchesSnapshot
            ),
            publish: publish
        )
    }

    var stopFileSearch: () -> Void = {
        FileSearchEngine.shared.stop()
    }

    var runningApplicationForResult: (LauncherApplicationResult) -> pid_t? = { result in
        let applications = NSWorkspace.shared.runningApplications
        let bundleURL = result.bundleURL.standardizedFileURL
        if let exact = applications.first(where: { $0.bundleURL?.standardizedFileURL == bundleURL }) {
            return exact.processIdentifier
        }
        guard let bundleIdentifier = result.bundleIdentifier else { return nil }
        return applications.first(where: { $0.bundleIdentifier == bundleIdentifier })?.processIdentifier
    }

    var runningApplicationPaths: @MainActor @Sendable () -> Set<String> = CommandPaletteRunningApplications.currentPaths

    var mostRecentWindowForPID: (WMController, pid_t) -> WindowHandle? = { controller, pid in
        controller.workspaceManager.mostRecentlyFocusedHandle(forPid: pid)
    }

    var navigateToApplicationWindow: @MainActor (WMController, WindowHandle) -> Bool = { controller, handle in
        controller.navigateToCommandPaletteWindow(handle)
    }

    var openApplication: (URL, @escaping @MainActor @Sendable (String?) -> Void) -> Void = { url, completion in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            let failure = error?.localizedDescription
            Task { @MainActor in completion(failure) }
        }
    }

    var openFile: (URL, @escaping @MainActor @Sendable (String?) -> Void) -> Void = { url, completion in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(url, configuration: configuration) { _, error in
            let failure = error?.localizedDescription
            Task { @MainActor in completion(failure) }
        }
    }

    var revealInFinder: (URL) -> Void = { url in
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    var copyFiles: ([URL]) -> Void = { urls in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
    }

    var copyText: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var recordLauncherLaunch: (WMController, String, String, String)
        -> Void = { controller, targetID, query, displayName in
            controller.settings.recordLauncherLaunch(targetID: targetID, query: query, displayName: displayName)
        }

    var summonWindowRight: @MainActor (WMController, WindowHandle, WindowToken, WorkspaceDescriptor.ID) -> Void = {
        controller,
        handle,
        anchorToken,
        anchorWorkspaceId in
        controller.summonCommandPaletteWindowRight(
            handle,
            anchorToken: anchorToken,
            anchorWorkspaceId: anchorWorkspaceId
        )
    }

    var moveWindowToWorkspace: @MainActor (WMController, WindowHandle, WorkspaceDescriptor.ID) -> Bool = {
        controller,
        handle,
        workspaceId in
        guard controller.workspaceManager.windowCount(in: workspaceId) == 0,
              controller.workspaceManager.handle(for: handle.id) === handle,
              let entry = controller.workspaceManager.entry(for: handle),
              entry.layoutReason == .standard,
              !controller.workspaceManager.isAppHidden(pid: handle.id.pid),
              entry.workspaceId != workspaceId,
              case .changed = controller.workspaceNavigationHandler.commitWindowMove(
                  handle: handle,
                  toWorkspaceId: workspaceId
              )
        else { return false }
        return true
    }

    var summonWindowRightOutcome: @MainActor (WMController, WindowHandle, CommandPaletteSummonAnchor?)
        -> WindowSummonRightOutcome = {
            controller,
            handle,
            anchor in
            guard let anchor else { return .noAnchor }
            return controller.windowActionHandler.summonWindowRightOutcome(
                handle: handle,
                anchorToken: anchor.token,
                anchorWorkspaceId: anchor.workspaceId
            )
        }

    var scheduleMenuAction: (@escaping () -> Void) -> Void = { action in
        let box = CommandPaletteActionBox(action)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            box.action()
        }
    }

    var performMenuAction: (AXUIElement) -> Void = { element in
        performAXAction(element, kAXPressAction as CFString, noteKey: "performPressFailed")
    }

    var clipboardItems: (WMController) -> [ClipboardPaletteItem] = { controller in
        controller.clipboardPaletteItems()
    }

    var isClipboardHistoryEnabled: (WMController) -> Bool = { controller in
        controller.settings.clipboard.historyEnabled
    }

    var setClipboardHistoryEnabled: (WMController, Bool) -> Void = { controller, isEnabled in
        controller.setClipboardHistoryEnabled(isEnabled)
    }

    var pasteboardChangeCount: () -> Int = { NSPasteboard.general.changeCount }

    var copyClipboardItem: (WMController, UUID) async -> Int? = { controller, id in
        await controller.copyClipboardItem(id: id)
    }

    var copyClipboardItemPlainText: (WMController, UUID) async -> Int? = { controller, id in
        await controller.copyClipboardItem(id: id, plainText: true)
    }

    var clipboardItemPreview: (WMController, UUID) async -> ClipboardPalettePreview? = { controller, id in
        await controller.clipboardItemPreview(id: id)
    }

    var setClipboardItemPinned: (WMController, UUID, Bool) async -> [ClipboardPaletteItem] = {
        controller,
        id,
        pinned in
        await controller.setClipboardItemPinned(pinned, id: id)
    }

    var observeClipboardItems: (WMController, (@MainActor @Sendable ([ClipboardPaletteItem]) -> Void)?) -> Void = {
        controller,
        observer in
        controller.clipboardHistoryService.onPaletteItemsChanged = observer
    }

    var deleteClipboardItem: (WMController, UUID) async -> [ClipboardPaletteItem] = { controller, id in
        await controller.deleteClipboardItem(id: id)
    }

    var clearClipboardHistory: (WMController) async throws -> [ClipboardPaletteItem] = { controller in
        try await controller.clearClipboardHistory()
    }

    var confirmClearClipboardHistory: () -> Bool = { Self.askToClearClipboardHistory() }
    var confirmForceQuit: (String) -> Bool = { Self.askToForceQuit($0) }
    var postPasteShortcut: () -> Bool = {
        let pasteLetter: InlineArray = [KeyboardLayoutKeyCode.letter("v")]
        guard let keyCode = KeyboardLayoutKeyCode.keyCodes(typing: pasteLetter, modifiers: UInt32(cmdKey))[0] else {
            return false
        }
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            return false
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)
        return true
    }

    var isSecureInputActive: () -> Bool = {
        IsSecureEventInputEnabled()
    }

    var isAccessibilityTrusted: () -> Bool = {
        AccessibilityAccess.isGranted
    }

    var isOwnWindowKey: () -> Bool = {
        NSApp.keyWindow != nil
    }

    var focusedInputProcessIdentifier: () -> pid_t? = {
        let system = AXUIElementCreateSystemWide()
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(
                  system,
                  kAXFocusedUIElementAttribute as CFString,
                  &value
              ) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            return nil
        }
        var pid: pid_t = 0
        guard AXUIElementGetPid(unsafeDowncast(value, to: AXUIElement.self), &pid) == .success else {
            return nil
        }
        return pid
    }

    var isLockScreenActive: (WMController) -> Bool = { controller in
        controller.isLockScreenActive
    }

    var focusedWindowID: (pid_t) -> CGWindowID? = { pid in
        let appElement = AXUIElementCreateApplication(pid)
        var windowValue: AnyObject?
        guard AXUIElementCopyAttributeValue(
                  appElement,
                  kAXFocusedWindowAttribute as CFString,
                  &windowValue
              ) == .success,
              let windowValue,
              CFGetTypeID(windowValue) == AXUIElementGetTypeID()
        else {
            return nil
        }
        return getWindowId(from: unsafeDowncast(windowValue, to: AXUIElement.self))
    }
}

extension CommandPaletteEnvironment {
    private static func submitLiveApplicationSearch(
        controller: WMController,
        query: String,
        chip: LauncherChip?,
        generation: Int,
        publish: @escaping @MainActor (Int, [LauncherSection<LauncherApplicationResult>], [LauncherChip]) -> Void
    ) {
        let service = ApplicationCatalogService.shared
        let settings = controller.settings
        let publishSnapshot: @MainActor () -> Void = { [weak service] in
            guard let service, service.hasLoadedCatalog else { return }
            if query.isEmpty {
                publish(
                    generation,
                    service.browse(
                        chip: chip,
                        hiddenSuggestions: settings.launcherHiddenSuggestions,
                        launchesFor: { settings.launcherLaunches(for: $0) }
                    ),
                    service.chips
                )
            } else {
                service.rank(
                    query: query,
                    chip: chip,
                    generation: generation,
                    language: CommandPaletteKeyboardLanguage.current(),
                    shortcutTarget: settings.launcherShortcutTarget(for: query),
                    launchesFor: { settings.launcherLaunches(for: $0) },
                    publish: { publishedGeneration, sections in
                        publish(publishedGeneration, sections, service.chips)
                    }
                )
            }
        }
        let firstSubmissionForOpening = service.onCatalogChanged == nil
        service.onCatalogChanged = publishSnapshot
        service.refreshIfNeeded(
            refreshMetadata: firstSubmissionForOpening,
            extraFolders: settings.launcher.appFolders
        )
        publishSnapshot()
    }

    private static func stopLiveApplicationSearch() {
        let service = ApplicationCatalogService.shared
        service.onCatalogChanged = nil
        service.cancelRanking()
    }
}

extension CommandPaletteEnvironment {
    private static func askToForceQuit(_ name: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Force Quit \(name)?"
        alert.informativeText = "\(name) stops right away, and its unsaved changes are lost."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Force Quit").keyEquivalent = ""
        return CommandPaletteMarkModal.run(alert) == .alertSecondButtonReturn
    }

    private static func askToClearClipboardHistory() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear Clipboard History?"
        alert
            .informativeText =
            "This removes unpinned clipboard history. Pinned items and the current system clipboard are unchanged."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
