// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMAutomation
@testable import OmniWMCtl
import OmniWMIPC
import XCTest

final class SystemCommandTests: XCTestCase {
    private let expected: [(IPCSystemCommand, String, String)] = [
        (.emptyTrash, "emptyTrash", "Empty Home Trash"),
        (.lockScreen, "lockScreen", "Lock Screen"),
        (.sleep, "sleep", "Sleep"),
        (.logOut, "logOut", "Log Out"),
        (.restart, "restart", "Restart"),
        (.shutDown, "shutDown", "Shut Down")
    ]

    func testSystemCommandsAreUnassignedSharedActionsInASystemCategory() throws {
        XCTAssertEqual(IPCSystemCommand.allCases, expected.map(\.0))
        XCTAssertEqual(HotkeyCategory.system.localizedDisplayName, "System")
        for (command, id, title) in expected {
            let spec = try XCTUnwrap(ActionCatalog.spec(for: .system(command)))
            XCTAssertEqual(spec.id, id)
            XCTAssertEqual(ActionCatalog.spec(for: id), spec)
            XCTAssertEqual(spec.title, title)
            XCTAssertEqual(HotkeyCommand.system(command).displayName, title)
            XCTAssertEqual(spec.category, .system)
            XCTAssertEqual(spec.layoutCompatibility, .shared)
            XCTAssertEqual(spec.defaultBinding, .unassigned)
            XCTAssertEqual(spec.visibility, .normal)
            XCTAssertEqual(spec.ipcCommandName, .system(command))
            XCTAssertNotNil(spec.ipcDescriptor)
            XCTAssertEqual(HotkeyBindingRegistry.command(for: id), .system(command))
        }
    }

    func testSystemCommandsRoundTripThroughHotkeysIPCAndCLI() throws {
        for (command, _, _) in expected {
            let request = IPCCommandRequest(.system(command))
            XCTAssertEqual(request.name, .system(command))
            let data = try JSONEncoder().encode(request)
            XCTAssertEqual(try JSONDecoder().decode(IPCCommandRequest.self, from: data), request)
            XCTAssertEqual(HotkeyCommand(direct: .system(command)), .system(command))
            XCTAssertEqual(IPCCommandRequest(commandWords: [command.rawValue]), request)

            let descriptors = IPCAutomationManifest.commandDescriptors(matching: [command.rawValue])
            let descriptor = try XCTUnwrap(descriptors.first { $0.name == .system(command) })
            XCTAssertEqual(descriptor.commandWords, [command.rawValue])
            XCTAssertTrue(descriptor.arguments.isEmpty)
            XCTAssertEqual(try IPCCommandRequest(name: descriptor.name, argumentValues: []), request)
        }
        XCTAssertTrue(CLIParser.usageText.contains("empty-trash"))
        XCTAssertTrue(CLICompletionSelector.suggestions(words: ["omniwmctl", "command", ""]).contains("shut-down"))
    }

    @MainActor
    func testSessionCommandsRunTheMatchingShellSessionAction() {
        let handler = CommandHandler(controller: WindowAdmissionTestSupport.controller(prefix: "SystemCommandTests"))
        var sessionCommands: [ShellSessionCommand] = []
        handler.runSessionCommand = { sessionCommands.append($0) }
        let routes: [(IPCSystemCommand, ShellSessionCommand)] = [
            (.lockScreen, .lock), (.sleep, .sleep), (.logOut, .logout), (.restart, .restart), (.shutDown, .shutdown)
        ]
        for (command, _) in routes {
            XCTAssertEqual(handler.performSystemCommand(command), .executed)
        }
        XCTAssertEqual(sessionCommands, routes.map(\.1))
    }

    @MainActor
    func testEmptyTrashAsksFirstAndReportsWhatRemains() async {
        let controller = WindowAdmissionTestSupport.controller(prefix: "SystemCommandTests")
        let handler = controller.commandHandler
        var reports: [String] = []
        handler.reportSystemCommandFailure = { reports.append($0) }
        handler.confirmEmptyTrash = { false }
        handler.emptyTrash = {
            XCTFail("Cancelled removal")
            return nil
        }
        XCTAssertEqual(handler.performSystemCommand(.emptyTrash), .noChange)

        handler.confirmEmptyTrash = { true }
        handler.emptyTrash = {
            XCTAssertFalse(Thread.isMainThread)
            return TrashEmptying.remainingItems
        }
        let bridge = IPCApplicationBridge(controller: controller, sessionToken: "test", authorizationToken: "test")
        let request = IPCRequest(id: "trash", command: .init(.system(.emptyTrash)), authorizationToken: "test")
        let failed = await bridge.response(for: request)
        XCTAssertEqual(failed.code, .windowActionFailed)
        XCTAssertEqual(reports, [TrashEmptying.remainingItems])

        handler.emptyTrash = { nil }
        let success = await bridge.response(for: request)
        XCTAssertEqual(success.status, .executed)
        XCTAssertEqual(reports, [TrashEmptying.remainingItems])
    }

    @MainActor
    func testEmptyTrashRejectsReentryDuringConfirmationAndAllowsRetryAfterCancel() async {
        let controller = WindowAdmissionTestSupport.controller(prefix: "SystemCommandTests")
        let handler = controller.commandHandler
        var prompts = 0
        handler.emptyTrash = { nil }
        handler.confirmEmptyTrash = { [unowned handler] in
            prompts += 1
            if prompts == 1 {
                XCTAssertEqual(handler.performSystemCommand(.emptyTrash), .noChange)
                return false
            }
            return true
        }

        XCTAssertEqual(handler.performSystemCommand(.emptyTrash), .noChange)
        XCTAssertEqual(prompts, 1)
        guard case let .pending(task) = handler.performSystemCommand(.emptyTrash) else {
            return XCTFail("Cancelling must allow a new request")
        }
        let result = await task.value
        XCTAssertEqual(result, .executed)
        XCTAssertEqual(prompts, 2)
    }

    @MainActor
    func testEmptyTrashDoesNotStartAnotherRemovalWhilePending() async {
        let controller = WindowAdmissionTestSupport.controller(prefix: "SystemCommandTests")
        let handler = controller.commandHandler
        handler.confirmEmptyTrash = { true }
        handler.emptyTrash = { nil }
        guard case let .pending(task) = handler.performSystemCommand(.emptyTrash) else {
            return XCTFail("Expected asynchronous removal")
        }
        XCTAssertEqual(handler.performSystemCommand(.emptyTrash), .noChange)
        let result = await task.value
        XCTAssertEqual(result, .executed)
    }

    func testEmptyingRemovesNestedItemsWithoutFollowingSymlinks() throws {
        let fileManager = FileManager.default
        let trash = try makeDirectory()
        let outside = try makeDirectory()
        let sentinel = outside.appendingPathComponent("sentinel")
        try "safe".write(to: sentinel, atomically: true, encoding: .utf8)
        try "old".write(to: trash.appendingPathComponent("old.txt"), atomically: true, encoding: .utf8)
        let nested = trash.appendingPathComponent("folder/nested", isDirectory: true)
        try fileManager.createDirectory(at: nested, withIntermediateDirectories: true)
        try "old".write(to: nested.appendingPathComponent("item"), atomically: true, encoding: .utf8)
        try fileManager.createSymbolicLink(at: trash.appendingPathComponent("link"), withDestinationURL: outside)

        XCTAssertNil(TrashEmptying.empty(in: trash))
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: trash.path), [])
        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "safe")
    }

    func testEmptyingDoesNotFollowAnOpenFolderRestoredOutsideTrash() throws {
        let trash = try makeDirectory()
        let outside = try makeDirectory()
        let folder = trash.appendingPathComponent("folder")
        let restored = outside.appendingPathComponent("restored")
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        try "keep".write(to: folder.appendingPathComponent("item"), atomically: true, encoding: .utf8)
        let root = open(trash.path, O_RDONLY | O_DIRECTORY)
        XCTAssertGreaterThanOrEqual(root, 0)
        defer { close(root) }
        var info = stat()
        XCTAssertEqual(fstat(root, &info), 0)
        let child = open(folder.path, O_RDONLY | O_DIRECTORY)
        XCTAssertGreaterThanOrEqual(child, 0)
        try manager.moveItem(at: folder, to: restored)
        try manager.createSymbolicLink(at: folder, withDestinationURL: restored)

        var prefix = Array("folder/".utf8CString.dropLast())
        XCTAssertFalse(TrashEmptying.removeContents(of: child, on: info.st_dev, root: root, path: &prefix))
        XCTAssertEqual(try String(contentsOf: restored.appendingPathComponent("item"), encoding: .utf8), "keep")
    }

    func testEmptyingRefusesRedirectedOrMissingRoot() throws {
        let fileManager = FileManager.default
        let parent = try makeDirectory()
        let outside = try makeDirectory()
        let sentinel = outside.appendingPathComponent("sentinel")
        try "safe".write(to: sentinel, atomically: true, encoding: .utf8)
        let link = parent.appendingPathComponent("trash")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: outside)

        XCTAssertEqual(TrashEmptying.empty(in: link), TrashEmptying.unreadableTrash)
        XCTAssertEqual(TrashEmptying.empty(in: parent.appendingPathComponent("missing")), TrashEmptying.unreadableTrash)
        XCTAssertEqual(TrashEmptying.empty(in: sentinel), TrashEmptying.unreadableTrash)
        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "safe")
    }

    func testEmptyingReportsUnreadableAndUnremovedItems() throws {
        let fileManager = FileManager.default
        let unreadable = try makeDirectory()
        try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { _ = try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: unreadable.path) }
        XCTAssertEqual(TrashEmptying.empty(in: unreadable), TrashEmptying.unreadableTrash)

        let locked = try makeDirectory()
        try "kept".write(to: locked.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { _ = try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        XCTAssertEqual(TrashEmptying.empty(in: locked), TrashEmptying.remainingItems)
        XCTAssertTrue(fileManager.fileExists(atPath: locked.appendingPathComponent("kept.txt").path))
    }

    func testEmptyingRemovesOtherItemsWhenOneDirectoryCannotBeRead() throws {
        let fileManager = FileManager.default
        let trash = try makeDirectory()
        let locked = trash.appendingPathComponent("locked", isDirectory: true)
        try fileManager.createDirectory(at: locked, withIntermediateDirectories: false)
        let kept = locked.appendingPathComponent("kept")
        let removed = trash.appendingPathComponent("removed")
        try "keep".write(to: kept, atomically: true, encoding: .utf8)
        try "remove".write(to: removed, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { _ = try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }

        XCTAssertEqual(TrashEmptying.empty(in: trash), TrashEmptying.remainingItems)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), "keep")
        XCTAssertFalse(fileManager.fileExists(atPath: removed.path))
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }
}
