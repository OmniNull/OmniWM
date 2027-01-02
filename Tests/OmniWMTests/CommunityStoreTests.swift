// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

extension CommunityCatalogTests {
    var maker: CatalogRepository {
        CatalogRepository(id: 41, fullName: "maker/widgets")
    }

    var ourStyles: ShellStyleRepository {
        ShellStyleRepository(folder: ShellStyleFixture.directory)
    }

    func store(
        _ packages: [CatalogPackage] = [], official: (any ShellStyleSource)? = nil, in context: Context,
        flexRecipes: FlexRecipeStore? = nil, session: URLSession = .shared,
        openPage: @escaping (URL) -> Void = { _ in }
    ) async throws -> CommunityStore {
        if official != nil {
            for style in try ShellStyleFixture.names() {
                try ShellStyleFixture.keepFonts(of: ShellStyleFixture.source(style))
            }
        }
        _ = ShellDefaults.sync(into: context.shell)
        try await context.configuration.refresh()
        try writeIndex(packages, in: context)
        let catalog = CommunityCatalog(
            configuration: context.configuration, source: CommunityCatalogSource(index: context.index),
            service: context.service, officialSource: official, flexRecipes: flexRecipes
        )
        await catalog.load()
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: context.root.appending(path: "config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: context.root.appending(path: "state"), deferSaves: false),
            autosaveEnabled: false
        )
        let desktop = ShellDesktopEditor(
            configuration: context.configuration, settings: settings, controller: WMController(settings: settings)
        )
        await desktop.follow()
        return CommunityStore(catalog: catalog, desktop: desktop, session: session, openPage: openPage) {
            CommunityTrial(parent: context.root)
        }
    }

    func clock(_ name: String, tags: [String] = [], in context: Context) throws -> CatalogPackage {
        try publish(
            id: "maker/widgets/widgets/\(name)", kind: .widget, name: name, version: firstVersion,
            files: widgetFiles(version: firstVersion), in: context, tags: tags, repository: maker
        )
    }

    func recipe(
        _ name: String, by repository: CatalogRepository? = nil, tags: [String] = [], in context: Context
    ) throws -> CatalogPackage {
        let repository = repository ?? maker
        return try publish(
            id: "\(repository.fullName)/flex/\(name)", kind: .flex, name: name, version: firstVersion, files: [
                CatalogPayloadFile(path: FlexRecipeStore.manifestName, data: Data("""
                return { format = 1, api = \(CatalogPackage.defaultAPI), name = "\(name)", version = "\(firstVersion)",
                         title = "\(name)", license = "MIT", category = "\(CatalogCategory.shortcutsAndModes.rawValue)" }
                """.utf8)),
                CatalogPayloadFile(path: FlexRecipeStore.entryName, data: Data("return {}".utf8))
            ], in: context, tags: tags, repository: repository
        )
    }

    func recipes(in context: Context) -> FlexRecipeStore {
        FlexRecipeStore(
            configDirectory: context.root.appending(path: "recipes", directoryHint: .isDirectory),
            stateDirectory: context.root.appending(path: "recipe-state", directoryHint: .isDirectory)
        )
    }

    func official(_ name: String, in store: CommunityStore) throws -> CommunityListing {
        try XCTUnwrap(store.catalog.sorted.first { $0.isOfficial && $0.name == name })
    }

    func testADraftHoldsOneStyleAndItsWidgetsInOrder() async throws {
        let context = try await context()
        let first = try clock("first-clock", in: context), second = try clock("second-clock", in: context)
        let store = try await store([first, second], official: ourStyles, in: context)
        let lake = try official("lake", in: store), sakura = try official("sakura", in: store)
        for pick in [.catalog(second), lake, .catalog(first), sakura] { store.toggle(pick) }
        XCTAssertEqual(store.draft.style, sakura.id)
        XCTAssertEqual(store.draft.widgets, [second.id, first.id])
        XCTAssertEqual(store.draft.picks, [sakura.id, second.id, first.id])
        store.toggle(.catalog(second))
        XCTAssertEqual(store.draft.picks, [sakura.id, first.id])
        store.clear()
        XCTAssertTrue(store.draft.isEmpty)
        XCTAssertEqual(context.configuration.config.profile, ShellDefaults.profile)
    }

    func testOnlyWhatTheBarCanShowNowGoesIntoADraft() async throws {
        let context = try await context()
        let widget = try clock("draft-clock", in: context), recipe = try recipe("draft-keys", in: context)
        let theirs = try publish(
            kind: .style, name: style, version: firstVersion, files: styleFiles(version: firstVersion), in: context
        )
        let store = try await store(
            [widget, recipe, theirs], official: ourStyles, in: context, flexRecipes: recipes(in: context)
        )
        let catalog = store.catalog
        XCTAssertTrue(try catalog.canTry(official("lake", in: store)))
        XCTAssertTrue(catalog.canTry(.catalog(widget)))
        XCTAssertFalse(catalog.canTry(.catalog(recipe)))
        XCTAssertFalse(catalog.canTry(.catalog(theirs)))
        store.toggle(.catalog(theirs))
        store.toggle(.catalog(recipe))
        XCTAssertTrue(store.draft.isEmpty)
        await catalog.installConfirmed(.catalog(theirs))
        XCTAssertTrue(catalog.canTry(.catalog(theirs)))
    }

    func testAWidgetAndTheRecipeWithItsNameShowUpOnce() async throws {
        let context = try await context()
        let stranger = CatalogRepository(id: maker.id + 1, fullName: "stranger/recipes")
        let widget = try clock("brew", in: context), lone = try clock("divider", in: context)
        let partner = try recipe("brew", in: context), other = try recipe("divider", by: stranger, in: context)
        let store = try await store(
            [widget, lone, partner, other], in: context, flexRecipes: recipes(in: context)
        )
        XCTAssertEqual(store.catalog.partner(of: .catalog(widget)), .catalog(partner))
        XCTAssertEqual(store.catalog.partner(of: .catalog(partner)), .catalog(widget))
        XCTAssertNil(store.catalog.partner(of: .catalog(lone)))
        XCTAssertNil(store.catalog.partner(of: .catalog(other)))
        XCTAssertEqual(store.catalog.siblings(of: .catalog(widget)), [.catalog(lone)])
        XCTAssertEqual(Set(store.listings.map(\.id)), [widget.id, lone.id, other.id])
        store.show(.kind(.flex))
        XCTAssertEqual(Set(store.listings.map(\.id)), [partner.id, other.id])
        store.show(.kind(.widget))
        XCTAssertEqual(Set(store.listings.map(\.id)), [widget.id, lone.id])
        XCTAssertEqual(store.shelves, [.everything, .kind(.widget), .kind(.flex)])
    }

    func testASearchFindsARecipeWhoseWidgetDoesNotMatch() async throws {
        let context = try await context()
        let widget = try clock("brew", tags: ["packages"], in: context)
        let partner = try recipe("brew", tags: ["packages", "schedule"], in: context)
        let store = try await store([widget, partner], in: context, flexRecipes: recipes(in: context))
        store.catalog.query = "packages"
        XCTAssertEqual(store.listings.map(\.id), [widget.id])
        store.catalog.query = "schedule"
        XCTAssertEqual(store.listings.map(\.id), [partner.id])
    }

    func testTheFirstViewStartsWithOurStylesAndKeepsItsOrder() async throws {
        let context = try await context()
        let widgets = try ["one", "two", "three"].map { try clock($0, in: context) }
        let store = try await store(widgets, official: ourStyles, in: context)
        let before = store.listings.map(\.id)
        let styles = store.listings.filter { $0.kind == .style }.map(\.name)
        XCTAssertEqual(styles, CommunityLook.styles.map(\.key))
        XCTAssertEqual(store.listings.prefix(widgets.count * 2).map { $0.kind == .style }, [
            true, false, true, false, true, false
        ])
        await store.use(.catalog(widgets[1]))
        await store.finish(try XCTUnwrap(store.question), approved: [widgets[1].id])
        XCTAssertTrue(store.catalog.isOnBar(.catalog(widgets[1])))
        XCTAssertEqual(store.listings.map(\.id), before)
        store.sort(by: .name)
        XCTAssertFalse(store.isMixed)
        let titles = store.listings.map(\.title)
        XCTAssertEqual(titles, titles.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    func testAWidgetIsAskedAboutThenPutOnTheBarWithOneUndo() async throws {
        let context = try await context()
        let widget = try clock("new-clock", in: context)
        let store = try await store([widget], in: context)
        let before = context.configuration.config.trailing
        await store.use(.catalog(widget))
        let question = try XCTUnwrap(store.question)
        XCTAssertEqual(question.items.map(\.id), [widget.id])
        XCTAssertEqual(context.configuration.config.trailing, before)
        XCTAssertFalse(store.catalog.exists(.catalog(widget)))
        await store.finish(question, approved: [widget.id])
        XCTAssertNil(store.question)
        XCTAssertEqual(context.configuration.config.trailing, [widget.name] + before, store.catalog.notice ?? "")
        XCTAssertEqual(store.done, .init(text: "\(widget.title) is on it.", recipes: []))
        XCTAssertFalse(store.catalog.canTry(.catalog(widget)))
        store.editor.undo.undo()
        await store.editor.flush()
        XCTAssertEqual(context.configuration.config.trailing, before)
        XCTAssertTrue(store.catalog.exists(.catalog(widget)))
    }

    func testNoToTheQuestionChangesNothing() async throws {
        let context = try await context()
        let widget = try clock("new-clock", in: context)
        let store = try await store([widget], in: context)
        let before = context.configuration.config
        store.toggle(.catalog(widget))
        await store.use()
        XCTAssertNotNil(store.question)
        store.cancelReview()
        XCTAssertNil(store.question)
        XCTAssertEqual(store.draft.picks, [widget.id])
        await store.use()
        await store.finish(try XCTUnwrap(store.question), approved: [])
        XCTAssertFalse(store.catalog.exists(.catalog(widget)))
        XCTAssertEqual(context.configuration.config, before)
        XCTAssertNil(store.done)
    }

    func testASecondClickKeepsTheFirstOnesPlace() async throws {
        let context = try await context()
        let widget = try clock("new-clock", in: context)
        let store = try await store([widget], in: context)
        async let first: Void = store.use(.catalog(widget))
        async let second: Void = store.use(.catalog(widget))
        _ = await (first, second)
        await store.finish(try XCTUnwrap(store.question), approved: [widget.id])
        XCTAssertEqual(context.configuration.config.trailing.first, widget.name)
        XCTAssertEqual(context.configuration.config.trailing.filter { $0 == widget.name }.count, 1)
    }

    func testADraftStaysAsItIsWhileItIsPutOnTheBar() async throws {
        let context = try await context()
        let widget = try clock("new-clock", in: context)
        let store = try await store([widget], official: ourStyles, in: context)
        let lake = try official("lake", in: store)
        store.toggle(lake)
        store.isApplying = true
        store.toggle(lake)
        store.toggle(.catalog(widget))
        store.clear()
        XCTAssertEqual(store.draft.picks, [lake.id])
        store.isApplying = false
        store.toggle(lake)
        XCTAssertTrue(store.draft.isEmpty)
    }

    func testClosingTheWindowForgetsTheQuestion() async throws {
        let context = try await context()
        let widget = try clock("new-clock", in: context)
        let store = try await store([widget], in: context)
        await store.use(.catalog(widget))
        XCTAssertNotNil(store.question)
        store.close()
        XCTAssertNil(store.question)
        XCTAssertNil(store.pending)
        XCTAssertTrue(store.catalog.confirmationSlotIsFree)
        XCTAssertFalse(store.catalog.exists(.catalog(widget)))
    }

    func testAStyleGoesOnWithTheApprovedWidgetsOnly() async throws {
        let context = try await context()
        let wanted = try clock("wanted-clock", in: context), refused = try clock("refused-clock", in: context)
        let store = try await store([wanted, refused], official: ourStyles, in: context)
        let lake = try official("lake", in: store)
        for pick in [lake, .catalog(wanted), .catalog(refused)] { store.toggle(pick) }
        XCTAssertTrue(store.asksFirst)
        await store.use()
        let question = try XCTUnwrap(store.question)
        XCTAssertEqual(question.items.filter(\.needsApproval).map(\.id), [wanted.id, refused.id])
        await store.finish(question, approved: [wanted.id])
        XCTAssertEqual(context.configuration.config.profile, lake.name, store.catalog.notice ?? "")
        XCTAssertEqual(context.configuration.config.trailing.first, wanted.name)
        XCTAssertFalse(context.configuration.config.trailing.contains(refused.name))
        XCTAssertFalse(store.catalog.exists(.catalog(refused)))
        XCTAssertTrue(store.draft.isEmpty)
        store.editor.undo.undo()
        await store.editor.flush()
        XCTAssertEqual(context.configuration.config.profile, ShellDefaults.profile)
        XCTAssertNil(store.editor.undo.name)
    }

    func testAFailedDownloadIsNamedAndTheRestGoesOn() async throws {
        let context = try await context()
        let good = try clock("good-clock", in: context), broken = try clock("broken-clock", in: context)
        let store = try await store([good, broken], official: ourStyles, in: context)
        try Data("bad download".utf8).write(to: context.catalog.appending(path: broken.asset.url))
        let lake = try official("lake", in: store)
        for pick in [lake, .catalog(good), .catalog(broken)] { store.toggle(pick) }
        await store.use()
        let question = try XCTUnwrap(store.question)
        XCTAssertEqual(question.failures.map(\.id), [broken.id])
        await store.finish(question, approved: [good.id])
        XCTAssertEqual(context.configuration.config.profile, lake.name)
        XCTAssertEqual(context.configuration.config.trailing.first, good.name)
        XCTAssertEqual(store.draft.picks, [broken.id])
        XCTAssertNotNil(store.done)
        XCTAssertTrue(try XCTUnwrap(store.catalog.notice).contains(broken.title))
    }

    func testOurOwnStyleGoesOnWithoutAQuestion() async throws {
        let context = try await context()
        let store = try await store(official: ourStyles, in: context)
        let lake = try official("lake", in: store)
        store.toggle(lake)
        XCTAssertFalse(store.asksFirst)
        await store.use()
        XCTAssertNil(store.question)
        XCTAssertEqual(context.configuration.config.profile, lake.name, store.catalog.notice ?? "")
        XCTAssertEqual(store.done?.text, "\(lake.title) is in use.")
    }

    func testAStyleWithoutLanesTakesNoWidgets() async throws {
        let context = try await context()
        let widget = try clock("spare-clock", in: context)
        let store = try await store([widget], official: ourStyles, in: context)
        let island = try official("vitreus", in: store)
        store.toggle(island)
        store.toggle(.catalog(widget))
        let picture = try await store.picture(of: store.draft, in: .init(isDark: false, scale: 1))
        XCTAssertEqual(picture?.takesWidgets, false)
        await store.use()
        await store.finish(try XCTUnwrap(store.question), approved: [widget.id])
        XCTAssertEqual(context.configuration.config.profile, island.name)
        XCTAssertTrue(context.configuration.config.trailing.isEmpty)
        XCTAssertTrue(store.catalog.exists(.catalog(widget)))
        XCTAssertNotNil(store.catalog.notice)
    }

    func testAWidgetThatArrivesDuringReviewIsNotPlacedByName() async throws {
        let context = try await context()
        let widget = try clock("arrived-clock", in: context)
        let store = try await store([widget], in: context)
        let listing = CommunityListing.catalog(widget)
        store.toggle(listing)
        await store.use()
        let question = try XCTUnwrap(store.question)
        let elsewhere = try await load([widget], in: context)
        let installed = await elsewhere.installConfirmed(listing)
        XCTAssertEqual(installed, .installed)
        await store.catalog.reload()
        await store.finish(question, approved: [widget.id])

        XCTAssertTrue(store.catalog.exists(listing))
        XCTAssertFalse(context.configuration.config.trailing.contains(widget.name))
        XCTAssertNil(store.editor.undo.name)
        XCTAssertNil(store.done)
        XCTAssertNotNil(store.catalog.notice)
        XCTAssertEqual(store.draft.picks, [widget.id])
    }

    func testAStaleAnswerCannotTakeANewerDraft() async throws {
        let context = try await context()
        let widget = try clock("retry-clock", in: context)
        let store = try await store([widget], in: context)
        store.toggle(.catalog(widget))
        await store.use()
        let stale = try XCTUnwrap(store.question)
        store.cancelReview()
        await store.use()
        let current = try XCTUnwrap(store.question)
        await store.finish(stale, approved: [widget.id])
        XCTAssertEqual(store.question?.id, current.id)
        XCTAssertFalse(store.catalog.exists(.catalog(widget)))
        await store.finish(current, approved: [widget.id])
        XCTAssertTrue(store.catalog.isOnBar(.catalog(widget)))
        XCTAssertTrue(store.draft.isEmpty)
    }

    func testAWidgetByOurOwnerStillAsksAndSaysItWasNotChecked() async throws {
        let context = try await context()
        let owner = ShellGitHubStyleSource.officialOwner
        let repository = CatalogRepository(id: maker.id, fullName: "\(owner)/widgets")
        let package = try publish(
            id: "\(repository.fullName)/widgets/\(widget)", kind: .widget, name: widget, version: firstVersion,
            files: widgetFiles(version: firstVersion) + [CatalogPayloadFile(
                path: "init.luau",
                data: Data("function render() return nil end".utf8)
            )],
            in: context, repository: repository
        )
        let catalog = try await load([package], in: context)
        let listing = CommunityListing.catalog(package)
        XCTAssertEqual(catalog.status(of: listing), .available)
        await catalog.requestReview([listing])
        XCTAssertEqual(catalog.review?.failures.map(\.message), [])
        let item = try XCTUnwrap(catalog.review?.items.first)
        XCTAssertTrue(item.needsApproval)
        XCTAssertTrue(item.facts.contains { $0.text.contains(owner) && $0.text.contains("wasn’t checked") })
        XCTAssertTrue(item.facts.contains { $0.text.contains("clipboard") && $0.text.contains("files you pick") })
    }

    func testAnEmptiedBarTakesItsFirstWidget() async throws {
        let context = try await context()
        let widget = try clock("first-clock", in: context)
        let store = try await store([widget], in: context)
        try await context.configuration.editBar(profile: ShellDefaults.profile) { layout in
            layout.leading = []
            layout.center = []
            layout.trailing = []
        }
        let place = CommunityStore.Surroundings(isDark: false, scale: 1)
        let empty = try await store.picture(of: store.draft, in: place)
        XCTAssertNil(empty)
        store.toggle(.catalog(widget))
        let filled = try await store.picture(of: store.draft, in: place)
        XCTAssertEqual(filled?.takesWidgets, true)
        await store.use()
        await store.finish(try XCTUnwrap(store.question), approved: [widget.id])
        XCTAssertEqual(context.configuration.config.trailing, [widget.name], store.catalog.notice ?? "")
    }

    func testNewOffersStartANewDraftFolder() async throws {
        let context = try await context()
        let store = try await store(official: ourStyles, in: context)
        store.tidy()
        let first = store.trial
        store.tidy()
        XCTAssertTrue(store.trial === first)
        store.catalog.styleOffers.removeAll { $0.listing.name == "lake" }
        store.tidy()
        XCTAssertFalse(store.trial === first)
    }

    func testFactsNameTheRepositoryNotTheClaimedAuthor() async throws {
        let context = try await context()
        let ours = ShellGitHubStyleSource.officialOwner
        let claimed = try publish(
            id: "maker/widgets/widgets/fake", kind: .widget, name: "fake", version: firstVersion,
            files: widgetFiles(version: firstVersion, network: [host]), in: context, author: ours,
            capabilities: .init(network: [host]), repository: maker
        )
        let fake = CommunityListing.catalog(claimed)
        XCTAssertEqual(fake.maker.tone, .warning)
        XCTAssertTrue(fake.maker.text.contains("maker"))
        XCTAssertFalse(fake.maker.text.contains(ours))
        XCTAssertTrue(fake.facts().contains { $0.text.contains(host) })
        let partner = CommunityListing.catalog(try recipe("fake", in: context))
        XCTAssertEqual(fake.facts().map(\.tone), [.warning, .notice])
        let paired = fake.facts(with: partner)
        XCTAssertEqual(paired.map(\.tone), [.warning, .notice, .notice])
        XCTAssertTrue(paired.contains { $0.text.contains("turned off") })
        XCTAssertFalse(partner.facts().contains { $0.text.contains("internet") })
    }
}
