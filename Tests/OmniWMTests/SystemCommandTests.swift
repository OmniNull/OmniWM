// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
@testable import OmniWMCtl
import OmniWMAutomation
import OmniWMIPC
import XCTest

final class SystemCommandTests: XCTestCase {
    private let expected: [(IPCSystemCommand, String, String)] = [
        (.emptyTrash, "emptyTrash", "Empty Trash"),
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
    func testEmptyTrashAsksFirstAndReportsWhatRemains() {
        let handler = CommandHandler(controller: WindowAdmissionTestSupport.controller(prefix: "SystemCommandTests"))
        var confirmations = 0
        var attempts = 0
        var reports: [String] = []
        handler.confirmEmptyTrash = {
            confirmations += 1
            return confirmations > 1
        }
        handler.emptyTrash = {
            attempts += 1
            return attempts == 1 ? TrashEmptying.remainingItems : nil
        }
        handler.reportSystemCommandFailure = { reports.append($0) }

        XCTAssertEqual(handler.performSystemCommand(.emptyTrash), .noChange)
        XCTAssertEqual(attempts, 0)
        XCTAssertEqual(handler.performSystemCommand(.emptyTrash), .windowActionFailed)
        XCTAssertEqual(reports, [TrashEmptying.remainingItems])
        XCTAssertEqual(handler.performSystemCommand(.emptyTrash), .executed)
        XCTAssertEqual(confirmations, 3)
        XCTAssertEqual(attempts, 2)
    }

    func testEmptyingRemovesEveryItemInEachDirectory() throws {
        let fileManager = FileManager.default
        let first = try makeDirectory()
        let second = try makeDirectory()
        try "old".write(to: first.appendingPathComponent("old.txt"), atomically: true, encoding: .utf8)
        try fileManager.createDirectory(
            at: first.appendingPathComponent("folder", isDirectory: true),
            withIntermediateDirectories: true
        )
        try "y".write(to: second.appendingPathComponent("y.txt"), atomically: true, encoding: .utf8)

        XCTAssertNil(TrashEmptying.empty(in: [first, second]))

        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: first.path), [])
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: second.path), [])
    }

    func testEmptyingReportsUnreadableAndUnremovedItems() throws {
        let fileManager = FileManager.default
        let unreadable = try makeDirectory()
        try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { _ = try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: unreadable.path) }
        XCTAssertEqual(TrashEmptying.empty(in: [unreadable]), TrashEmptying.unreadableTrash)

        let locked = try makeDirectory()
        try "kept".write(to: locked.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { _ = try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        XCTAssertEqual(TrashEmptying.empty(in: [locked]), TrashEmptying.remainingItems)
        XCTAssertTrue(fileManager.fileExists(atPath: locked.appendingPathComponent("kept.txt").path))
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }
}
