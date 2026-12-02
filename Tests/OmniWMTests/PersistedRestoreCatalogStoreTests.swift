// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class PersistedRestoreCatalogStoreTests: XCTestCase {
    private static let boundaryStep: Duration = .nanoseconds(1)

    func testTerminationKeepsOnlyWindowsClosedWithinTheGracePeriod() throws {
        let harness = Harness()
        let closedEarlier = try Self.entry(pid: 41, windowId: 1)
        let openAtQuit = try Self.entry(pid: 41, windowId: 2)

        harness.store.noteWindowDeparted(Self.token(of: closedEarlier), entry: closedEarlier)
        harness.clock.now += Self.boundaryStep
        harness.store.noteWindowDeparted(Self.token(of: openAtQuit), entry: openAtQuit)
        harness.clock.now += PersistedRestoreCatalogStore.departedWindowGracePeriod
        XCTAssertEqual(harness.savedEntries(), [])
        harness.store.noteProcessTerminated(pid: Self.token(of: openAtQuit).pid)

        XCTAssertEqual(harness.savedEntries(), [openAtQuit])
    }

    func testTerminationSupersedesOnlyTheBootReservationThatItsWindowReplaces() throws {
        let sharedTitle = "Shell"
        let bootEntry = try Self.entry(pid: 40, windowId: 1, title: sharedTitle)
        let twinBootEntry = try Self.entry(pid: 39, windowId: 5, title: sharedTitle)
        let catalog = PersistedWindowRestoreCatalog(entries: [bootEntry, twinBootEntry])
        let bootClaim = PersistedWindowRestoreConsumptionKey(entry: bootEntry)
        let harness = Harness(bootCatalog: catalog)
        let previousLaunch = try Self.entry(pid: 41, windowId: 3)
        let latestLaunch = try Self.entry(pid: 42, windowId: 4, title: sharedTitle)
        let latestToken = Self.token(of: latestLaunch)
        let originalToken = WindowToken(pid: latestToken.pid, windowId: latestToken.windowId + 1)

        harness.store.noteWindowDeparted(Self.token(of: previousLaunch), entry: previousLaunch)
        harness.store.noteProcessTerminated(pid: Self.token(of: previousLaunch).pid)
        harness.clock.now += PersistedRestoreCatalogStore.relaunchClaimPeriod / 2
        harness.store.noteConsumed(
            bootClaim,
            from: .boot(index: try XCTUnwrap(catalog.entries.firstIndex(of: bootEntry))),
            by: originalToken,
            reservingEntryForItsTitle: true
        )
        harness.store.noteRekeyed(from: originalToken, to: latestToken)
        harness.store.noteWindowDeparted(latestToken, entry: latestLaunch)
        harness.store.noteProcessTerminated(pid: latestToken.pid)

        XCTAssertEqual(harness.savedEntries(), [latestLaunch])
        XCTAssertEqual(harness.store.supersededBootEntries, [bootClaim])
    }

    func testAnotherProcessQuittingKeepsAWindowStillWaitingForItsOwnProcessToQuit() throws {
        let harness = Harness()
        let quitFirst = try Self.entry(pid: 41, windowId: 1)
        let quitLast = try Self.entry(pid: 42, windowId: 2)

        harness.store.noteWindowDeparted(Self.token(of: quitLast), entry: quitLast)
        harness.store.noteWindowDeparted(Self.token(of: quitFirst), entry: quitFirst)
        harness.store.noteProcessTerminated(pid: Self.token(of: quitFirst).pid)
        harness.clock.now += PersistedRestoreCatalogStore.departedWindowGracePeriod
        harness.store.noteProcessTerminated(pid: Self.token(of: quitLast).pid)

        XCTAssertEqual(harness.savedEntries(), [quitLast])
    }

    func testProcessWithAReusedPidDoesNotExtendAnEarlierDeparture() throws {
        let harness = Harness()
        let earlier = try Self.entry(pid: 41, windowId: 1, bundleId: "com.example.other")
        let later = try Self.entry(pid: 41, windowId: 2)

        let betweenQuits = PersistedRestoreCatalogStore.relaunchClaimPeriod / 2
        harness.store.noteWindowDeparted(Self.token(of: earlier), entry: earlier)
        harness.store.noteProcessTerminated(pid: Self.token(of: earlier).pid)
        harness.clock.now += betweenQuits
        harness.store.noteWindowDeparted(Self.token(of: later), entry: later)
        harness.store.noteProcessTerminated(pid: Self.token(of: later).pid)
        harness.clock.now += betweenQuits + Self.boundaryStep

        XCTAssertEqual(harness.savedEntries(), [later])
    }

    func testTerminationWithoutRecentWindowsKeepsTheBundlesBootEntries() throws {
        let title = "Shell"
        let bootEntry = try Self.entry(pid: 40, windowId: 1, title: title)
        let catalog = PersistedWindowRestoreCatalog(entries: [bootEntry])
        let harness = Harness(bootCatalog: catalog)
        let closedEarlier = try Self.entry(pid: 41, windowId: 2, title: title)
        let closedToken = Self.token(of: closedEarlier)

        harness.store.noteConsumed(
            PersistedWindowRestoreConsumptionKey(entry: bootEntry),
            from: .boot(index: catalog.entries.startIndex),
            by: closedToken,
            reservingEntryForItsTitle: true
        )
        harness.store.noteWindowDeparted(closedToken, entry: closedEarlier)
        harness.clock.now += PersistedRestoreCatalogStore.departedWindowGracePeriod + Self.boundaryStep
        harness.store.noteProcessTerminated(pid: closedToken.pid)

        XCTAssertEqual(harness.savedEntries(), [])
        XCTAssertTrue(harness.store.supersededBootEntries.isEmpty)
    }

    func testDepartedEntryRemainsClaimableThroughTheRelaunchClaimPeriod() throws {
        let harness = Harness()
        let departed = try Self.entry(pid: 41, windowId: 1)
        harness.store.noteWindowDeparted(Self.token(of: departed), entry: departed)
        harness.store.noteProcessTerminated(pid: Self.token(of: departed).pid)

        harness.clock.now += PersistedRestoreCatalogStore.relaunchClaimPeriod
        XCTAssertEqual(harness.store.claimableDepartedEntries, [departed])
        XCTAssertTrue(harness.store.hasRestoreCandidates)

        harness.clock.now += Self.boundaryStep
        XCTAssertEqual(harness.store.claimableDepartedEntries, [])
        XCTAssertFalse(harness.store.hasRestoreCandidates)
    }

    func testSavedCatalogDropsAnAppWhoseRelaunchClaimPeriodExpiredBeforeTheSave() throws {
        let harness = Harness()
        let quitEarlier = try Self.entry(pid: 41, windowId: 1, bundleId: "com.example.earlier")
        let quitRecently = try Self.entry(pid: 42, windowId: 2)

        let betweenQuits = PersistedRestoreCatalogStore.relaunchClaimPeriod / 2
        harness.store.noteWindowDeparted(Self.token(of: quitEarlier), entry: quitEarlier)
        harness.store.noteProcessTerminated(pid: Self.token(of: quitEarlier).pid)
        harness.clock.now += betweenQuits
        harness.store.noteWindowDeparted(Self.token(of: quitRecently), entry: quitRecently)
        harness.store.noteProcessTerminated(pid: Self.token(of: quitRecently).pid)
        harness.clock.now += betweenQuits + Self.boundaryStep

        XCTAssertEqual(harness.savedEntries(), [quitRecently])
    }

    func testOnlyClaimsOfBootEntriesAreRecordedAsConsumedBootEntries() throws {
        let bootEntry = try Self.entry(pid: 40, windowId: 1, bundleId: "com.example.other")
        let bootCatalog = PersistedWindowRestoreCatalog(entries: [bootEntry])
        let harness = Harness(bootCatalog: bootCatalog)
        let departed = try Self.entry(pid: 41, windowId: 2)
        harness.store.noteWindowDeparted(Self.token(of: departed), entry: departed)
        harness.store.noteProcessTerminated(pid: Self.token(of: departed).pid)
        harness.store.noteConsumed(
            PersistedWindowRestoreConsumptionKey(entry: departed),
            from: .departure,
            by: WindowToken(pid: 42, windowId: 3)
        )
        harness.store.noteConsumed(
            PersistedWindowRestoreConsumptionKey(entry: bootEntry),
            from: .boot(index: bootCatalog.entries.startIndex),
            by: WindowToken(pid: 43, windowId: 4)
        )

        XCTAssertEqual(harness.store.consumedBootEntries, [PersistedWindowRestoreConsumptionKey(entry: bootEntry)])
    }

    func testBootClaimLeavesTheDepartureWithTheSameIdentityAvailable() throws {
        let bootEntry = try Self.entry(pid: 41, windowId: 1)
        let bootCatalog = PersistedWindowRestoreCatalog(entries: [bootEntry])
        let harness = Harness(bootCatalog: bootCatalog)
        let token = Self.token(of: bootEntry)
        let claim = PersistedWindowRestoreConsumptionKey(entry: bootEntry)
        harness.store.noteWindowDeparted(token, entry: bootEntry)
        harness.store.noteProcessTerminated(pid: token.pid)

        harness.store.noteConsumed(claim, from: .boot(index: bootCatalog.entries.startIndex), by: token)

        XCTAssertEqual(harness.store.consumedBootEntries, [claim])
        XCTAssertEqual(harness.store.claimableDepartedEntries, [bootEntry])
    }

    private static func token(of entry: PersistedWindowRestoreEntry) -> WindowToken {
        WindowToken(pid: entry.identity?.pid ?? 0, windowId: entry.identity?.windowId ?? 0)
    }

    private static func entry(
        pid: pid_t,
        windowId: Int,
        bundleId: String = "com.example.app",
        title: String? = nil
    ) throws -> PersistedWindowRestoreEntry {
        let metadata = ManagedReplacementMetadata(
            bundleId: bundleId,
            workspaceId: WorkspaceDescriptor.ID(),
            mode: .tiling,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: title ?? "Window \(windowId)",
            windowLevel: 0,
            parentWindowId: nil,
            frame: nil
        )
        return try PersistedWindowRestoreEntry(
            key: XCTUnwrap(PersistedWindowRestoreKey(metadata: metadata)),
            identity: XCTUnwrap(
                PersistedWindowRestoreIdentity(token: WindowToken(pid: pid, windowId: windowId), metadata: metadata)
            ),
            restoreIntent: PersistedRestoreIntent(
                workspaceName: "2",
                topologyProfile: TopologyProfile(monitors: []),
                preferredMonitor: nil,
                floatingFrame: nil,
                normalizedFloatingOrigin: nil,
                restoreToFloating: false,
                rescueEligible: false
            )
        )
    }
}

@MainActor
private final class Harness {
    final class Clock {
        var now = ContinuousClock.now
    }

    final class SavedCatalog {
        var latest: PersistedWindowRestoreCatalog?
    }

    let clock = Clock()
    let store: PersistedRestoreCatalogStore
    private let saved = SavedCatalog()

    init(bootCatalog: PersistedWindowRestoreCatalog = .empty) {
        let saved = saved
        store = PersistedRestoreCatalogStore(
            bootCatalog: bootCatalog,
            buildSnapshot: { RestoreCatalogBuildSnapshot(entries: []) },
            save: { saved.latest = $0 }
        )
        let clock = clock
        store.now = { clock.now }
    }

    func savedEntries() -> [PersistedWindowRestoreEntry] {
        store.flushNow()
        return saved.latest?.entries ?? []
    }
}
