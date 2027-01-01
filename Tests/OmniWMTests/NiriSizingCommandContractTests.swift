// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMAutomation
import OmniWMIPC
import XCTest

final class NiriSizingCommandContractTests: XCTestCase {
    func testNewSizingActionsExposeAxisRelativeContracts() throws {
        let cycle = try XCTUnwrap(ActionCatalog.spec(for: .sizing(.cycleSizeForward)))
        XCTAssertEqual(cycle.id, "cycleSizeForward")
        XCTAssertEqual(cycle.layoutCompatibility, .shared)
        XCTAssertEqual(cycle.category, .layout)
        XCTAssertEqual(cycle.ipcCommandName, .sizing(.cycleSizeForward))

        let primary = try XCTUnwrap(
            ActionCatalog.spec(for: .sizing(.resizeContainerPrimarySpan(grow: true)))
        )
        XCTAssertEqual(primary.id, "resizeContainerPrimarySpan.grow")
        XCTAssertEqual(primary.layoutCompatibility, .shared)
        XCTAssertEqual(primary.category, .layout)
        XCTAssertNil(primary.ipcCommandName)

        let secondary = try XCTUnwrap(ActionCatalog.spec(for: .sizing(.resetWindowSecondarySpan)))
        XCTAssertEqual(secondary.id, "resetWindowSecondarySpan")
        XCTAssertEqual(secondary.layoutCompatibility, .niri)
        XCTAssertEqual(secondary.ipcCommandName, .sizing(.resetWindowSecondarySpan))
    }

    func testRemovedSizingActionIDsAreAbsent() {
        let removedIDs = [
            "cycleColumnWidthForward",
            "cycleColumnWidthBackward",
            "cycleWindowWidthForward",
            "cycleWindowWidthBackward",
            "cycleWindowHeightForward",
            "cycleWindowHeightBackward",
            "toggleColumnFullWidth",
            "expandColumnToAvailableWidth",
            "resetWindowHeight",
            "setColumnWidth.decrease10Percent",
            "setColumnWidth.increase10Percent",
            "setWindowWidth.decrease10Percent",
            "setWindowWidth.increase10Percent",
            "setWindowHeight.decrease10Percent",
            "setWindowHeight.increase10Percent"
        ]

        for id in removedIDs {
            XCTAssertNil(ActionCatalog.spec(for: id))
        }
    }

    func testSizingManifestUsesNewPathsAndCompatibility() throws {
        let cycle = try XCTUnwrap(
            IPCAutomationManifest.commandDescriptors(matching: ["cycle-size", "forward"]).first
        )
        XCTAssertEqual(cycle.name, .sizing(.cycleSizeForward))
        XCTAssertEqual(cycle.path, "command cycle-size forward")
        XCTAssertEqual(cycle.layoutCompatibility, .shared)

        let setPrimary = try XCTUnwrap(
            IPCAutomationManifest.commandDescriptor(for: .sizing(.setContainerPrimarySpan))
        )
        XCTAssertEqual(setPrimary.commandWords, ["set-container-primary-span"])
        XCTAssertEqual(setPrimary.arguments.map(\.kind), [.sizeChange])
        XCTAssertEqual(setPrimary.layoutCompatibility, .niri)
    }

    func testSizingRequestsRoundTripWithNewWireNames() throws {
        let requests: [(IPCCommandRequest, String)] = [
            (.init(.sizing(.cycleSizeForward)), "cycle-size-forward"),
            (.init(.sizing(.cycleWindowPrimarySpanBackward)), "cycle-window-primary-span-backward"),
            (.init(.sizing(.cycleWindowSecondarySpanForward)), "cycle-window-secondary-span-forward"),
            (.init(.sizing(.toggleContainerFullPrimarySpan)), "toggle-container-full-primary-span"),
            (.init(.sizing(.expandContainerToAvailablePrimarySpan)), "expand-container-to-available-primary-span"),
            (.init(.sizing(.resetWindowSecondarySpan)), "reset-window-secondary-span"),
            (.init(.sizing(.setContainerPrimarySpan(change: .setProportion(50)))), "set-container-primary-span"),
            (.init(.sizing(.setWindowPrimarySpan(change: .adjustFixed(10)))), "set-window-primary-span"),
            (.init(.sizing(.setWindowSecondarySpan(change: .adjustProportion(-10)))), "set-window-secondary-span")
        ]

        for (request, expectedName) in requests {
            let data = try JSONEncoder().encode(request)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(object["name"] as? String, expectedName)
            XCTAssertEqual(try JSONDecoder().decode(IPCCommandRequest.self, from: data), request)
        }
    }

    func testRemovedSizingWireNamesDoNotDecode() {
        let removedNames = [
            "cycle-column-width-forward",
            "cycle-column-width-backward",
            "cycle-window-width-forward",
            "cycle-window-width-backward",
            "cycle-window-height-forward",
            "cycle-window-height-backward",
            "toggle-column-full-width",
            "expand-column-to-available-width",
            "reset-window-height",
            "set-column-width",
            "set-window-width",
            "set-window-height"
        ]

        for rawValue in removedNames {
            XCTAssertNil(IPCCommandName(rawValue: rawValue))
            XCTAssertThrowsError(
                try JSONDecoder().decode(
                    IPCCommandRequest.self,
                    from: Data(#"{"name":"\#(rawValue)"}"#.utf8)
                )
            )
        }
    }

    func testNiriSizingSettingsRoundTripOnlyNewKeys() throws {
        var export = SettingsExport.defaults()
        export.niri.visibleContainerCount = 4
        export.niri.containerPrimarySpanPresets = [0.25, 0.5, 0.75]
        export.niri.defaultContainerPrimarySpan = 0.5

        let data = try SettingsLuauDocument.initialSource(export)
        let source = String(decoding: data, as: UTF8.self)
        let decoded = try SettingsLuauFixture.decode(data)

        XCTAssertTrue(source.contains("visibleContainerCount = 4"))
        XCTAssertEqual(
            try SettingsLuauFixture.fields(in: data)["niri"]?["containerPrimarySpanPresets"],
            .list([.number(0.25), .number(0.5), .number(0.75)])
        )
        XCTAssertTrue(source.contains("defaultContainerPrimarySpan = 0.5"))
        XCTAssertFalse(source.contains("maxVisibleColumns"))
        XCTAssertFalse(source.contains("columnWidthPresets"))
        XCTAssertFalse(source.contains("defaultColumnWidth"))
        XCTAssertEqual(decoded.niri.visibleContainerCount, 4)
        XCTAssertEqual(decoded.niri.containerPrimarySpanPresets, [0.25, 0.5, 0.75])
        XCTAssertEqual(decoded.niri.defaultContainerPrimarySpan, 0.5)
    }
}
