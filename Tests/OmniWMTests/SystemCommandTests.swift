// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMAutomation
@testable import OmniWMCtl
import OmniWMIPC
import Synchronization
import XCTest

final class SystemCommandTests: XCTestCase {
    private let expected: [(IPCSystemCommand, String, String)] = [
        (.emptyTrash, "emptyTrash", "Empty Trash…"),
        (.lockScreen, "lockScreen", "Lock Screen"),
        (.sleep, "sleep", "Sleep"),
        (.logOut, "logOut", "Log Out…"),
        (.restart, "restart", "Restart Mac…"),
        (.shutDown, "shutDown", "Shut Down Mac…")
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
    func testSessionCommandsRunTheMatchingSessionActionAndReportARefusal() {
        let handler = makeHandler()
        var requested: [ShellSessionCommand] = []
        var isAccepted = true
        handler.system.runSession = {
            requested.append($0)
            return isAccepted
        }
        let routes: [(command: IPCSystemCommand, session: ShellSessionCommand)] = [
            (.lockScreen, .lock), (.sleep, .sleep), (.logOut, .logout), (.restart, .restart), (.shutDown, .shutdown)
        ]
        XCTAssertEqual(routes.map(\.command), IPCSystemCommand.allCases.filter { $0 != .emptyTrash })
        for route in routes { XCTAssertEqual(handler.performSystemCommand(route.command), .executed) }
        XCTAssertEqual(requested, routes.map(\.session))

        isAccepted = false
        for route in routes { XCTAssertEqual(handler.performSystemCommand(route.command), .windowActionFailed) }
    }

    @MainActor
    func testEmptyTrashDeletesNothingWithoutAYes() async {
        let handler = makeHandler()
        handler.system.emptyTrash = {
            XCTFail("Nothing may be deleted after Cancel")
            return nil
        }
        var questions = 0
        handler.system.confirmEmptyTrash = { [unowned handler] in
            questions += 1
            XCTAssertEqual(handler.performSystemCommand(.emptyTrash), .noChange)
            return false
        }
        for asked in 1 ... 2 {
            let outcome = await handler.performSystemCommand(.emptyTrash).finished()
            XCTAssertEqual(outcome, .noChange)
            XCTAssertEqual(questions, asked)
        }
    }

    @MainActor
    func testEmptyTrashFinishesAfterTheLastItemAndReportsWhatRemains() async {
        let handler = makeHandler()
        let isDeleted = Mutex(false)
        handler.system.confirmEmptyTrash = { true }
        handler.system.emptyTrash = {
            XCTAssertFalse(Thread.isMainThread)
            isDeleted.withLock { $0 = true }
            return nil
        }
        handler.system.reportTrashProblem = { XCTFail($0) }
        let emptying = handler.performSystemCommand(.emptyTrash)
        XCTAssertEqual(handler.performSystemCommand(.emptyTrash), .noChange)
        let outcome = await emptying.finished()
        XCTAssertEqual(outcome, .executed)
        XCTAssertTrue(isDeleted.withLock { $0 })

        handler.system.emptyTrash = { TrashEmptying.incomplete }
        let reported = expectation(description: "the problem is reported")
        handler.system.reportTrashProblem = {
            XCTAssertEqual($0, TrashEmptying.incomplete)
            reported.fulfill()
        }
        let refused = await handler.performSystemCommand(.emptyTrash).finished()
        XCTAssertEqual(refused, .windowActionFailed)
        await fulfillment(of: [reported], timeout: failureBound)
    }

    @MainActor
    func testOtherMainThreadWorkRunsWhileTheTrashQuestionIsOpen() async {
        let handler = makeHandler()
        handler.system.confirmEmptyTrash = {
            let other = XCTestExpectation(description: "other work")
            DispatchQueue.main.async { other.fulfill() }
            XCTAssertEqual(XCTWaiter().wait(for: [other], timeout: failureBound), .completed)
            return false
        }
        let outcome = await handler.performSystemCommand(.emptyTrash).finished()
        XCTAssertEqual(outcome, .noChange)
    }

    @MainActor
    func testACommandThatIsStillRunningIsAnsweredOnceItIsDone() async {
        let controller = WindowAdmissionTestSupport.controller(prefix: "SystemCommandTests")
        let outcomes: [ExternalCommandResult] = [.executed, .noChange, .windowActionFailed]
        for outcome in outcomes {
            let answered = expectation(description: "\(outcome)")
            var isDone = false
            let work = Task { @MainActor in
                isDone = true
                return outcome
            }
            IPCCommandIntake(
                perform: { _ in .pending(work) },
                completion: {
                    XCTAssertTrue(isDone)
                    XCTAssertEqual($0, outcome)
                    answered.fulfill()
                }
            ).run(on: controller)
            await fulfillment(of: [answered], timeout: failureBound)
        }
    }

    func testEmptyingDeletesNestedItemsAndLinksButNotWhatTheyPointTo() throws {
        let trash = try makeDirectory()
        let kept = try makeDirectory().appendingPathComponent("kept")
        try Data().write(to: kept)
        let nested = trash.appendingPathComponent("folder/nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        for item in [trash.appendingPathComponent(".hidden"), nested.appendingPathComponent("item")] {
            try Data().write(to: item)
        }
        try FileManager.default.createSymbolicLink(
            at: nested.appendingPathComponent("link"), withDestinationURL: kept.deletingLastPathComponent()
        )

        XCTAssertNil(TrashEmptying.empty(trash))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertNil(TrashEmptying.empty(trash))
    }

    func testEmptyingRefusesATrashThatIsALinkOrCannotBeRead() throws {
        let folder = try makeDirectory()
        let kept = folder.appendingPathComponent("kept")
        try Data().write(to: kept)
        let link = try makeDirectory().appendingPathComponent("trash")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)

        for trash in [link, folder.appendingPathComponent("missing"), kept] {
            XCTAssertEqual(TrashEmptying.empty(trash), TrashEmptying.unreadable, trash.path)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }

    func testEmptyingKeepsWhatIsNotOnTheDriveOfTheHomeFolder() throws {
        let otherDrive: (inout stat?) -> Void = { $0?.st_dev += 1 }
        let unknown: (inout stat?) -> Void = { $0 = nil }
        for (name, change) in [("another drive", otherDrive), ("an unknown drive", unknown)] {
            let trash = try makeDirectory()
            let (kept, other) = (trash.appendingPathComponent("kept"), trash.appendingPathComponent("other"))
            for item in [kept, other] { try Data().write(to: item) }
            func status(changing changed: URL) -> (URL) -> stat? {
                { item in
                    var status = TrashEmptying.status(of: item)
                    if item.lastPathComponent == changed.lastPathComponent { change(&status) }
                    return status
                }
            }

            XCTAssertEqual(TrashEmptying.empty(trash, status: status(changing: trash)), TrashEmptying.unreadable, name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), name)

            XCTAssertEqual(TrashEmptying.empty(trash, status: status(changing: kept)), TrashEmptying.incomplete, name)
            XCTAssertEqual(
                try FileManager.default.contentsOfDirectory(atPath: trash.path), [kept.lastPathComponent], name
            )
        }
    }

    func testAnItemTakenOutOfTheTrashMeanwhileIsNoProblem() throws {
        let trash = try makeDirectory()
        let taken = trash.appendingPathComponent("taken")
        try Data().write(to: taken)

        XCTAssertNil(TrashEmptying.empty(trash, status: { item in
            let status = TrashEmptying.status(of: item)
            if item.lastPathComponent == taken.lastPathComponent { try? FileManager.default.removeItem(at: taken) }
            return status
        }))
    }

    func testEmptyingGoesOnAfterAnItemThatCannotBeDeleted() throws {
        let trash = try makeDirectory()
        let locked = trash.appendingPathComponent("a locked folder")
        let kept = locked.appendingPathComponent("kept")
        let other = trash.appendingPathComponent("b")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
        try Data().write(to: kept)
        try Data().write(to: other)
        let permissions = try FileManager.default.attributesOfItem(atPath: locked.path)[.posixPermissions]
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: permissions as Any], ofItemAtPath: locked.path)
        }

        XCTAssertEqual(TrashEmptying.empty(trash), TrashEmptying.incomplete)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
    }

    @MainActor
    private func makeHandler() -> CommandHandler {
        let controller = WindowAdmissionTestSupport.controller(prefix: "SystemCommandTests")
        addTeardownBlock { @MainActor in _ = controller }
        return controller.commandHandler
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }
}
