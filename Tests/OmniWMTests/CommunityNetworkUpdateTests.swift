// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

extension CommunityCatalogTests {
    func testAnUpdateWithTheSameHostsAndNoOtherChangesInstallsWithoutASheet() async throws {
        let context = try await context()
        let capabilities = CatalogCapabilities(network: [host])
        let first = try publishWidget(firstVersion, in: context, capabilities: capabilities)
        var catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        let second = try publishWidget(secondVersion, in: context, capabilities: capabilities)
        catalog = try await load([second], in: context)

        await catalog.requestUpdate(.catalog(second))

        XCTAssertNil(catalog.pendingUpdate)
        XCTAssertEqual(catalog.notice?.hasPrefix("The previous copy is kept at "), true)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: widgetFolder(context))?.version, secondVersion)
    }

    func testConfirmingAPreviewWhoseInstalledCopyChangedAsksForANewReview() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        let second = try publishWidget(secondVersion, in: context, capabilities: CatalogCapabilities(network: [host]))
        catalog = try await load([second], in: context)
        await catalog.requestUpdate(.catalog(second))
        let pending = try XCTUnwrap(catalog.pendingUpdate)

        let folder = widgetFolder(context)
        var receipt = try XCTUnwrap(ShellStyleInstaller.receipt(in: folder))
        receipt.capabilities = nil
        try JSONEncoder().encode(receipt).write(to: folder.appendingPathComponent(ShellStyleInstaller.receiptName))
        await catalog.load()
        await catalog.update(pending.listing, confirmedEdits: false)

        XCTAssertEqual(catalog.notice, "\(pending.listing.name) changed. Review the update again.")
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: folder)?.version, firstVersion)
    }

    func testAPendingUpdateIsRefusedAfterCommunityRefreshesToANewerOffer() async throws {
        let context = try await context()
        let thirdVersion = "1.2.0"
        let first = try publishWidget(firstVersion, in: context)
        var catalog = try await load([first], in: context)
        await catalog.installConfirmed(.catalog(first))
        let second = try publishWidget(secondVersion, in: context, capabilities: CatalogCapabilities(network: [host]))
        catalog = try await load([second], in: context)
        await catalog.requestUpdate(.catalog(second))
        let pending = try XCTUnwrap(catalog.pendingUpdate)

        let third = try publishWidget(thirdVersion, in: context, capabilities: CatalogCapabilities(network: [host]))
        try writeIndex([third], in: context)
        await catalog.reload()
        await catalog.update(pending.listing, confirmedEdits: false)

        XCTAssertEqual(catalog.notice, "\(pending.listing.name) changed. Review the update again.")
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: widgetFolder(context))?.version, firstVersion)
    }
}
