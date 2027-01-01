// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

extension CommunityCatalogTests {
    private func reviewWidget(_ name: String, in context: Context) throws -> CatalogPackage {
        try publish(
            kind: .widget, name: name, version: firstVersion, files: widgetFiles(version: firstVersion), in: context
        )
    }

    func testReviewInstallsOnlyTheApprovedBytesOnce() async throws {
        let context = try await context()
        let accepted = try publishWidget(firstVersion, in: context)
        let declined = try reviewWidget("second-clock", in: context)
        let catalog = try await load([accepted, declined], in: context)
        let entries: [CommunityListing] = [.catalog(declined), .catalog(accepted)]
        await catalog.requestReview(entries + [.catalog(accepted)])
        let review = try XCTUnwrap(catalog.review)
        XCTAssertEqual(review.items.map(\.listing), entries)
        XCTAssertTrue(review.items.allSatisfy(\.needsApproval))
        XCTAssertTrue(review.failures.isEmpty)
        XCTAssertFalse(catalog.confirmationSlotIsFree)
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))

        try Data("changed after review".utf8).write(to: context.catalog.appending(path: accepted.asset.url))
        let result = await catalog.install(review, approved: [accepted.id])
        XCTAssertEqual(result, [accepted.id: .installed])
        for file in widgetFiles(version: firstVersion) {
            XCTAssertEqual(try Data(contentsOf: widgetFolder(context).appending(path: file.path)), file.data)
        }
        let repeated = await catalog.install(review, approved: [declined.id])
        XCTAssertTrue(repeated.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: catalog.location(of: .catalog(declined)).path))
        XCTAssertNil(catalog.review)
        XCTAssertTrue(catalog.confirmationSlotIsFree)
    }

    func testReviewKeepsSuccessfulDownloadsInDraftOrder() async throws {
        let context = try await context()
        let first = try reviewWidget("zen-clock", in: context)
        let broken = try reviewWidget("broken-clock", in: context)
        let last = try reviewWidget("early-clock", in: context)
        let catalog = try await load([last, broken, first], in: context)
        try Data("bad download".utf8).write(to: context.catalog.appending(path: broken.asset.url))
        await catalog.requestReview([.catalog(first), .catalog(broken), .catalog(last)])
        let review = try XCTUnwrap(catalog.review)
        XCTAssertEqual(review.items.map(\.id), [first.id, last.id])
        XCTAssertEqual(review.failures.map(\.id), [broken.id])
        XCTAssertFalse(try XCTUnwrap(review.failures.first).message.isEmpty)
        let result = await catalog.install(review, approved: [first.id, broken.id, last.id])
        XCTAssertEqual(result, [first.id: .installed, last.id: .installed])
        XCTAssertNil(catalog.receipt(for: .catalog(broken)))
        XCTAssertEqual(catalog.receipt(for: .catalog(last))?.catalog, last.id)
        XCTAssertEqual(catalog.receipt(for: .catalog(first))?.catalog, first.id)
    }

    func testReviewRejectsANewerListingAndAnExistingCopyIndividually() async throws {
        let context = try await context()
        let original = try publishWidget(firstVersion, in: context)
        let copy = try reviewWidget("local-clock", in: context)
        let last = try reviewWidget("final-clock", in: context)
        let catalog = try await load([original, copy, last], in: context)
        await catalog.requestReview([.catalog(original), .catalog(copy), .catalog(last)])
        let review = try XCTUnwrap(catalog.review)
        let replacement = try publishWidget(secondVersion, in: context)
        try writeIndex([replacement, copy, last], in: context)
        let local = catalog.location(of: .catalog(copy))
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        let contents = Data("return {}".utf8)
        try contents.write(to: local.appending(path: "init.luau"))
        await catalog.reload()

        let result = await catalog.install(review, approved: [original.id, copy.id, last.id])
        guard case .failed = result[original.id], case .failed = result[copy.id] else {
            return XCTFail("Only the unchanged listing was eligible")
        }
        XCTAssertEqual(result[last.id], .installed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
        XCTAssertEqual(try Data(contentsOf: local.appending(path: "init.luau")), contents)
        XCTAssertEqual(catalog.receipt(for: .catalog(last))?.catalog, last.id)
    }

    func testReviewReportsAPlacementFailureEvenWhenTheNextOneSucceeds() async throws {
        let context = try await context()
        let first = try publishWidget(firstVersion, in: context)
        let last = try reviewWidget("other-clock", in: context)
        let catalog = try await load([first, last], in: context)
        await catalog.requestReview([.catalog(first), .catalog(last)])
        let review = try XCTUnwrap(catalog.review)
        let folder = widgetFolder(context)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let local = folder.appending(path: "init.luau")
        let bytes = Data("return {}".utf8)
        try bytes.write(to: local)

        let result = await catalog.install(review, approved: [first.id, last.id])
        guard case let .failed(reason) = result[first.id] else { return XCTFail("A copy appeared on disk") }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertEqual(try Data(contentsOf: local), bytes)
        XCTAssertEqual(result[last.id], .installed)
        XCTAssertEqual(catalog.receipt(for: .catalog(last))?.catalog, last.id)
    }

    func testACancelledReviewCannotConsumeTheNewReviewOfTheSameListing() async throws {
        let context = try await context()
        let package = try publishWidget(firstVersion, in: context)
        let catalog = try await load([package], in: context)
        let listing = CommunityListing.catalog(package)
        await catalog.requestReview([listing])
        let old = try XCTUnwrap(catalog.review)
        XCTAssertEqual(old.items.map(\.listing), [listing])
        XCTAssertFalse(catalog.confirmationSlotIsFree)
        catalog.cancelReview()
        XCTAssertNil(catalog.review)
        XCTAssertTrue(catalog.confirmationSlotIsFree)
        await catalog.requestReview([listing])
        let current = try XCTUnwrap(catalog.review)
        let stale = await catalog.install(old, approved: [package.id])
        XCTAssertTrue(stale.isEmpty)
        XCTAssertEqual(catalog.review?.id, current.id)
        catalog.cancelReview()
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
        XCTAssertTrue(catalog.busy.isEmpty)
    }
}

@MainActor
extension ShellDesktopEditorTests {
    func testReviewDownloadsAtMostThreeStylesAndOnlySkipsApprovalWithoutPrograms() async throws {
        let local = try await fixture()
        let parallelLimit = 3
        let started = expectation(description: "First group of downloads")
        started.expectedFulfillmentCount = parallelLimit
        let source = ReviewStyles(started)
        let catalog = styleCatalog(local.configuration, official: source)
        await catalog.load()
        let requested = try source.names.map { try offeredStyle(in: catalog, named: $0) }
        let loading = Task { _ = await catalog.requestReview(requested) }
        await fulfillment(of: [started], timeout: failureBound)
        XCTAssertFalse(catalog.confirmationSlotIsFree)
        await source.release()
        await loading.value
        let peak = await source.peak
        XCTAssertEqual(peak, parallelLimit)
        let review = try XCTUnwrap(catalog.review)
        XCTAssertEqual(review.items.map(\.listing), requested)
        let program = try XCTUnwrap(review.items.first { $0.listing.name == source.withProgram })
        XCTAssertEqual(review.items.filter(\.needsApproval).map(\.listing.name), [source.withProgram])
        XCTAssertEqual(program.programs, ShellGitHubStyleBrowseFixture.programFiles.filter(\.executable).map(\.path))
        let results = await catalog.install(review, approved: [])
        for item in requested {
            if item.name == source.withProgram {
                XCTAssertNil(results[item.id])
                XCTAssertEqual(catalog.status(of: item), .available)
            } else {
                XCTAssertEqual(results[item.id], .installed)
                XCTAssertEqual(catalog.status(of: item), .installed)
            }
        }
    }

    func testReviewCancellationDiscardsLateDownloads() async throws {
        let local = try await fixture()
        let started = expectation(description: "Download is in progress")
        let source = ReviewStyles(started)
        let catalog = styleCatalog(local.configuration, official: source)
        await catalog.load()
        let style = try offeredStyle(in: catalog, named: source.withProgram)
        let loading = Task { _ = await catalog.requestReview([style]) }
        await fulfillment(of: [started], timeout: failureBound)
        catalog.cancelReview()
        await source.release()
        await loading.value
        XCTAssertNil(catalog.review)
        XCTAssertTrue(catalog.confirmationSlotIsFree)
        XCTAssertTrue(catalog.busy.isEmpty)
        XCTAssertEqual(catalog.status(of: style), .available)
    }
}

private actor ReviewStyles: ShellStyleSource {
    let source = "checkout:/review"
    let withProgram = "helper-style"
    let names = ["west-style", "helper-style", "south-style", "east-style", "north-style"]
    private let started: XCTestExpectation
    private var released = false
    private var downloads: [CheckedContinuation<Void, Never>] = []
    private(set) var peak = 0

    init(_ started: XCTestExpectation) {
        self.started = started
    }

    func styles() throws -> [ShellStyleListing] {
        try names.map { name in
            try ShellStyleListing(
                name: name, manifest: ShellStyleManifest.parse(ShellGitHubStyleBrowseFixture.manifest(name: name)),
                folder: URL(fileURLWithPath: "/review/\(name)", isDirectory: true)
            )
        }
    }

    func payload(for listing: ShellStyleListing) async throws -> ShellStylePayload {
        if !released {
            await withCheckedContinuation { continuation in
                downloads.append(continuation)
                peak = max(peak, downloads.count)
                started.fulfill()
            }
        }
        let files = [
            ShellStyleFile(
                path: ShellStyleManifest.fileName, data: ShellGitHubStyleBrowseFixture.manifest(name: listing.name),
                executable: false
            ),
            ShellStyleFile(path: "shell.luau", data: Data("return {}".utf8), executable: false)
        ] + (listing.name == withProgram ? ShellGitHubStyleBrowseFixture.programFiles : [])
        return ShellStylePayload(name: listing.name, source: source, files: files)
    }

    func release() {
        released = true
        for download in downloads.reversed() { download.resume() }
        downloads.removeAll()
    }
}

extension CommunityCatalogTests {
    func testReviewKeepsApprovalsSeparateForAWidgetAndRecipeWithOneName() async throws {
        let context = try await context()
        let store = FlexRecipeStore(
            configDirectory: context.root.appending(path: "config", directoryHint: .isDirectory),
            stateDirectory: context.root.appending(path: "state", directoryHint: .isDirectory)
        )
        let clock = try publishWidget(firstVersion, in: context)
        let recipe = try publish(
            id: "omniwm-tests/flex/\(widget)", kind: .flex, name: widget, version: firstVersion, files: [
                CatalogPayloadFile(path: FlexRecipeStore.manifestName, data: Data("""
                return { format = 1, api = \(CatalogPackage.defaultAPI), name = "\(widget)", version = "\(firstVersion)",
                         title = "Clock keys", license = "MIT", category = "\(CatalogCategory.shortcutsAndModes.rawValue)" }
                """.utf8)),
                CatalogPayloadFile(path: FlexRecipeStore.entryName, data: Data("return {}".utf8))
            ], in: context
        )
        let catalog = try await load([clock, recipe], in: context, flexRecipes: store)
        await catalog.requestReview([.catalog(clock), .catalog(recipe)])
        let review = try XCTUnwrap(catalog.review)
        XCTAssertEqual(review.items.filter(\.needsApproval).map(\.id), [clock.id, recipe.id])
        let result = await catalog.install(review, approved: [recipe.id])
        XCTAssertEqual(result, [recipe.id: .installed])
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgetFolder(context).path))
        let installed = try XCTUnwrap(store.recipes.first)
        XCTAssertEqual(installed.name, widget)
        XCTAssertFalse(installed.enabled)
    }
}
