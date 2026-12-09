// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation
@testable import OmniWM
import Synchronization
import XCTest

@MainActor
final class NetworkPermissionsPageTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/shell/lake/widgets", isDirectory: true)

    private func schema(_ widget: String, network: [String], purpose: String? = nil) -> ShellRootSettings {
        ShellRootSettings(
            widget: widget, options: [:], network: network, purpose: purpose,
            folder: folder.appendingPathComponent(widget), source: "/shell/lake/widgets/" + widget
        )
    }

    private func descriptor(
        _ widget: String,
        network: [String] = [],
        provider: [String]? = nil,
        purpose: String? = nil
    ) -> ShellComponentDescriptor {
        ShellComponentDescriptor(
            widget: widget, title: widget.capitalized, icon: "circle", views: [], uses: [], options: [:],
            capabilities: ShellComponentCapabilities(network: network, provider: provider != nil, purpose: purpose),
            providerCommand: provider, folder: folder.appendingPathComponent(widget)
        )
    }

    private func catalog(_ descriptors: [ShellComponentDescriptor]) -> ShellConfigurationCatalog {
        ShellConfigurationCatalog(
            directories: [], root: "lake",
            entries: descriptors.map { .init(widget: $0.widget, sources: [$0.folder], descriptor: $0, error: nil) },
            settings: nil, bytes: [], schema: []
        )
    }

    private func declaration(
        _ principal: ShellWidgetPrincipal,
        title: String,
        purpose: String? = nil,
        hosts: [String],
        overrides: [String] = []
    ) -> ShellNetworkDeclaration {
        ShellNetworkDeclaration(
            principal: principal, title: title, purpose: purpose,
            declaredHosts: Set(hosts), overrideHosts: Set(overrides)
        )
    }

    private func page(
        declarations: [ShellNetworkDeclaration] = [],
        descriptors: [ShellComponentDescriptor] = [],
        apps: [ShellComponentDescriptor] = [],
        decisions: ShellPermissionDecisions = ShellPermissionDecisions(),
        managed: ShellManagedPolicy = ShellManagedPolicy(),
        pending: [ShellPermissionPrompts.Request] = [],
        saved: ShellPermissionDecisions? = nil
    ) -> NetworkPermissionsPage {
        NetworkPermissionsPage(
            declarations: declarations,
            catalog: catalog(descriptors),
            apps: apps,
            permissions: ShellNetworkPermissions(decisions: decisions, managed: managed).snapshot,
            pending: pending,
            saved: saved
        )
    }

    func testWidgetsListEveryDeclaringPrincipalWithItsHostStates() {
        let ci = descriptor("ci-status", network: ["API.GitHub.com."], purpose: "Shows build status")
        let weather = schema("weather", network: ["blocked.example", "api.example", "org.example"], purpose: "Forecast")
        let lake = schema("lake", network: ["root.example"])
        var decisions = ShellPermissionDecisions()
        decisions.setNetwork(.allowed, hosts: ["api.example"], for: weather.principal(.bar))
        decisions.setNetwork(.denied, hosts: ["git.example.com"], for: ci.principal)
        var managed = ShellManagedPolicy()
        managed.allowedHosts = ["org.example"]
        managed.blockedHosts = ["blocked.example"]

        let page = self.page(
            declarations: [
                declaration(
                    ci.principal, title: ci.title, purpose: ci.capabilities.purpose, hosts: ci.capabilities.network,
                    overrides: ["git.example.com"]
                ),
                declaration(lake.principal(.root), title: ShellBarLayout.title(of: lake.widget), hosts: lake.network),
                declaration(
                    weather.principal(.bar), title: ShellBarLayout.title(of: weather.widget), purpose: weather.purpose,
                    hosts: weather.network
                )
            ],
            descriptors: [ci, descriptor("battery")],
            decisions: decisions,
            managed: managed
        )

        XCTAssertEqual(page.widgets.map(\.anchor), ["component:ci-status", "root:lake", "bar:weather"])
        XCTAssertEqual(page.widgets[0].purpose, "Shows build status")
        XCTAssertEqual(page.widgets[0].hosts, [
            .init(name: "api.github.com", declaredByShellConfig: false, state: .notAsked),
            .init(name: "git.example.com", declaredByShellConfig: true, state: .denied)
        ])
        XCTAssertEqual(page.widgets[1].principal, ShellWidgetPrincipal(
            role: .root, name: "lake", source: "/shell/lake/widgets/lake"
        ))
        XCTAssertEqual(page.widgets[2].purpose, "Forecast")
        XCTAssertEqual(page.widgets[2].hosts.map(\.state), [.allowed, .blockedByOrganization, .allowedByOrganization])
        XCTAssertEqual(page.widgets[2].hosts.map(\.decision), [.allowed, nil, nil])
    }

    func testAnAppNamedLikeAWidgetKeepsItsOwnRowsWithoutTheWidgetsExtensions() throws {
        let widget = descriptor("ci-status", network: ["widget.example"], provider: ["widget.sh"])
        let app = ShellComponentDescriptor(
            widget: widget.widget, title: "CI App", icon: "app", views: [], uses: [], options: [:],
            capabilities: ShellComponentCapabilities(network: ["app.example"], provider: true),
            providerCommand: ["app.sh"], folder: URL(fileURLWithPath: "/shell/apps/ci-status", isDirectory: true)
        )

        let page = self.page(
            declarations: [declaration(
                widget.principal, title: widget.title, hosts: widget.capabilities.network,
                overrides: ["git.example.com"]
            )],
            descriptors: [widget],
            apps: [app, widget, app]
        )

        XCTAssertEqual(page.widgets.count, 2)
        XCTAssertEqual(Set(page.widgets.map(\.id)).count, page.widgets.count)
        XCTAssertEqual(Set(page.widgets.map(\.anchor)), [NetworkPermissionsPage.anchor(.component, widget.widget)])
        XCTAssertEqual(page.programs.count, 2)
        XCTAssertEqual(Set(page.programs.map(\.id)).count, page.programs.count)
        let appRow = try XCTUnwrap(page.widgets.first { $0.principal == app.principal })
        XCTAssertEqual(appRow.hosts.map(\.name), ["app.example"])
        let widgetRow = try XCTUnwrap(page.widgets.first { $0.principal == widget.principal })
        XCTAssertEqual(widgetRow.hosts.map(\.name), ["git.example.com", "widget.example"])
    }

    func testAUserDenyWinsOverAnOrganizationPreapproval() {
        let weather = schema("weather", network: ["org.example"])
        var decisions = ShellPermissionDecisions()
        decisions.setNetwork(.denied, hosts: ["org.example"], for: weather.principal(.bar))
        var managed = ShellManagedPolicy()
        managed.allowedHosts = ["org.example"]
        XCTAssertEqual(
            page(
                declarations: [declaration(weather.principal(.bar), title: "Weather", hosts: weather.network)],
                decisions: decisions, managed: managed
            ).widgets[0].hosts.map(\.state),
            [.denied]
        )
    }

    func testProgramsReportTrustStateAndKeepUniqueAnchors() {
        let converter = descriptor("converter", provider: ["provider.pl"])
        let mixed = descriptor("mixed", network: ["api.example"], provider: ["run.sh"])
        let idle = descriptor("idle", provider: ["idle.sh"])
        let pending = ShellProviderApproval(principal: converter.principal, command: ["provider.pl"], sha256: "new")
        var decisions = ShellPermissionDecisions()
        decisions.setProgram(.allowed, for: pending.withDigest("old"))
        decisions.setProgram(.allowed, for: ShellProviderApproval(
            principal: mixed.principal, command: ["run.sh"], sha256: "aa"
        ))
        decisions.setProgram(.denied, for: ShellProviderApproval(
            principal: idle.principal, command: ["idle.sh"], sha256: "bb"
        ))
        let descriptors = [converter, mixed, idle, descriptor("plain")]
        let declarations = [declaration(mixed.principal, title: mixed.title, hosts: mixed.capabilities.network)]

        let page = self.page(
            declarations: declarations, descriptors: descriptors, decisions: decisions, pending: [.program(pending)]
        )
        XCTAssertEqual(
            page.programs.map(\.anchor),
            ["component:converter", "program.component:mixed", "component:idle"]
        )
        XCTAssertEqual(page.programs.map(\.state), [
            .needsApproval(pending),
            .allowed(ShellProviderApproval(principal: mixed.principal, command: ["run.sh"], sha256: "aa")),
            .denied
        ])
        XCTAssertEqual(page.widgets.map(\.anchor), ["component:mixed"])

        var managed = ShellManagedPolicy()
        managed.providersAllowed = false
        XCTAssertEqual(
            self.page(descriptors: descriptors, decisions: decisions, managed: managed, pending: [.program(pending)])
                .programs.map(\.state),
            [.blockedByOrganization, .blockedByOrganization, .blockedByOrganization]
        )
        XCTAssertEqual(self.page(descriptors: [converter]).programs.map(\.state), [.notAsked])
    }

    func testAManagedOnlyRefreshInvalidatesThePageAndTheNextPageShowsTheManagedStates() {
        let converter = descriptor("converter", network: ["api.example"], provider: ["provider.pl"])
        let approved = ShellProviderApproval(principal: converter.principal, command: ["provider.pl"], sha256: "aa")
        var decisions = ShellPermissionDecisions()
        decisions.setNetwork(.allowed, hosts: ["api.example"], for: converter.principal)
        decisions.setProgram(.allowed, for: approved)
        let permissions = ShellNetworkPermissions(decisions: decisions)
        let installed = catalog([converter])
        let declarations = [declaration(
            converter.principal,
            title: converter.title,
            hosts: converter.capabilities.network
        )]
        let page = {
            NetworkPermissionsPage(
                declarations: declarations, catalog: installed, apps: [],
                permissions: permissions.snapshot, pending: []
            )
        }
        let invalidations = Mutex(0)
        let before = withObservationTracking {
            page()
        } onChange: {
            invalidations.withLock { $0 += 1 }
        }
        XCTAssertEqual(before.widgets.map { $0.hosts.map(\.state) }, [[.allowed]])
        XCTAssertEqual(before.programs.map(\.state), [.allowed(approved)])
        XCTAssertFalse(permissions.update(decisions: decisions))
        XCTAssertEqual(invalidations.withLock { $0 }, 0)

        var managed = ShellManagedPolicy()
        managed.blockedHosts = ["api.example"]
        managed.providersAllowed = false
        managed.blockedServices = [.weather]
        managed.invalidKeys = [.blockedServices]
        XCTAssertTrue(permissions.update(managed: managed))
        XCTAssertEqual(invalidations.withLock { $0 }, 1)
        let after = page()
        XCTAssertEqual(after.widgets.map { $0.hosts.map(\.state) }, [[.blockedByOrganization]])
        XCTAssertEqual(after.programs.map(\.state), [.blockedByOrganization])
        XCTAssertEqual(permissions.snapshot.access(.weather), .blocked)
        XCTAssertEqual(permissions.snapshot.managed.invalidKeys, [.blockedServices])
    }

    func testSavedDecisionsForHostsNoLongerDeclaredStayListedAndResetAlone() {
        let weather = schema("weather", network: ["api.example"])
        let retired = ShellWidgetPrincipal(role: .component, name: "retired", source: "origin:9/widget/widgets/retired")
        let settings = ShellPermissionSettings()
        settings.setNetwork(.allowed, hosts: ["api.example"], for: weather.principal(.bar))
        settings.setNetwork(.denied, hosts: ["old.example"], for: weather.principal(.bar))
        settings.setNetwork(.allowed, hosts: ["gone.example"], for: retired)
        let declarations = [declaration(weather.principal(.bar), title: "Weather", hosts: weather.network)]

        let page = self.page(declarations: declarations, decisions: settings.decisions)
        XCTAssertEqual(page.widgets.map(\.principal), [weather.principal(.bar), retired])
        XCTAssertEqual(page.widgets[0].hosts, [
            .init(name: "api.example", declaredByShellConfig: false, state: .allowed),
            .init(name: "old.example", declaredByShellConfig: false, state: .denied, declared: false)
        ])
        XCTAssertEqual(page.widgets[1].hosts, [
            .init(name: "gone.example", declaredByShellConfig: false, state: .allowed, declared: false)
        ])

        settings.setNetwork(nil, hosts: ["old.example"], for: weather.principal(.bar))
        let after = self.page(declarations: declarations, decisions: settings.decisions)
        XCTAssertEqual(
            after.widgets[0].hosts,
            [.init(name: "api.example", declaredByShellConfig: false, state: .allowed)]
        )
        XCTAssertEqual(after.widgets[1].principal, retired)
    }

    func testAnUndeclaredDecisionShowsItsStoredChoiceUnderAManagedBlock() {
        let weather = schema("weather", network: [])
        var decisions = ShellPermissionDecisions()
        decisions.setNetwork(.denied, hosts: ["old.example"], for: weather.principal(.bar))
        var managed = ShellManagedPolicy()
        managed.blockedHosts = ["old.example"]

        XCTAssertEqual(self.page(decisions: decisions, managed: managed).widgets.map(\.hosts), [[
            .init(name: "old.example", declaredByShellConfig: false, state: .denied, declared: false)
        ]])
    }

    func testProgramRowsKeepRetiredVersionsSeparateAndRevocable() throws {
        var current = descriptor("converter", provider: ["provider.pl"])
        let command = try XCTUnwrap(current.providerCommand)
        let principal = ShellWidgetPrincipal(
            role: .component,
            name: current.widget,
            source: "origin:9/widget/converter"
        )
        let old = ShellProviderApproval.Key(
            subject: .saved(principal), command: command, version: "1.0.0", payload: "old payload"
        )
        let new = ShellProviderApproval.Key(
            subject: .saved(principal), command: command, version: "2.0.0", payload: "new payload"
        )
        current.providerApprovalKey = new
        let oldApproval = ShellProviderApproval(key: old, sha256: "old executable")
        let newApproval = ShellProviderApproval(key: new, sha256: "new executable")
        let settings = ShellPermissionSettings()
        settings.setProgram(.allowed, for: oldApproval)
        settings.setProgram(.allowed, for: newApproval)

        let programs = page(descriptors: [current], decisions: settings.decisions).programs
        XCTAssertEqual(programs.map(\.id), [new, old])
        XCTAssertEqual(programs.map(\.key.version), [new.version, old.version])
        XCTAssertEqual(programs.map(\.declared), [true, false])
        XCTAssertEqual(programs.map(\.state), [.allowed(newApproval), .allowed(oldApproval)])

        settings.resetProgram(old)
        XCTAssertEqual(page(descriptors: [current], decisions: settings.decisions).programs, [programs[0]])
    }

    func testResetProgramRemovesOnlyThatProgramsDecision() {
        let settings = ShellPermissionSettings()
        let principal = descriptor("converter", provider: ["provider.pl"]).principal
        let first = ShellProviderApproval(principal: principal, command: ["provider.pl"], sha256: "aa")
        let second = ShellProviderApproval(principal: principal, command: ["other.pl"], sha256: "bb")
        settings.setProgram(.denied, for: first)
        settings.setProgram(.allowed, for: second)
        settings.resetProgram(first.key)
        XCTAssertEqual(settings.decisions.programs.map(\.command), [["other.pl"]])
    }
}

extension NetworkPermissionsPageTests {
    func testCopiedAllowsRemainVisibleUntilTheyAreApprovedOnThisMac() throws {
        let host = "api.example"
        let retiredHost = "old.example"
        var widget = descriptor("converter", network: [host], provider: ["provider.pl"])
        let principal = ShellWidgetPrincipal(
            role: .component, name: widget.widget, source: "origin:9/widget/\(widget.widget)"
        )
        let command = try XCTUnwrap(widget.providerCommand)
        let program = ShellProviderApproval(principal: principal, command: command, sha256: "current executable")
        widget.providerApprovalKey = program.key
        let retired = ShellProviderApproval(
            key: .init(subject: .saved(principal), command: command, version: "1.0.0"),
            sha256: "retired executable"
        )
        let declarations = [declaration(principal, title: widget.title, hosts: widget.capabilities.network)]
        var saved = ShellPermissionDecisions()
        saved.setNetwork(.allowed, hosts: [host, retiredHost], for: principal)
        saved.setProgram(.allowed, for: program)
        saved.setProgram(.allowed, for: retired)
        saved.setLink(.allowed, for: principal)

        let pending = page(declarations: declarations, descriptors: [widget], saved: saved)
        XCTAssertEqual(pending.widgets.flatMap(\.hosts), [
            .init(name: host, declaredByShellConfig: false, state: .awaitingLocalApproval),
            .init(name: retiredHost, declaredByShellConfig: false, state: .awaitingLocalApproval, declared: false)
        ])
        XCTAssertEqual(pending.programs.map(\.declared), [true, false])
        XCTAssertEqual(pending.programs.map(\.state), [
            .awaitingLocalApproval(program), .awaitingLocalApproval(retired)
        ])
        XCTAssertEqual(pending.links.map(\.id), [principal])
        XCTAssertEqual(pending.links.map(\.awaitingLocalApproval), [true])

        let confirmed = page(declarations: declarations, descriptors: [widget], decisions: saved, saved: saved)
        XCTAssertEqual(confirmed.widgets.flatMap(\.hosts).map(\.state), [.allowed, .allowed])
        XCTAssertEqual(confirmed.programs.map(\.state), [.allowed(program), .allowed(retired)])
        XCTAssertEqual(confirmed.links.map(\.awaitingLocalApproval), [false])

        let changedProgram = ShellProviderApproval(key: program.key, sha256: "changed executable")
        XCTAssertEqual(
            page(descriptors: [widget], pending: [.program(changedProgram)], saved: saved).programs.first?.state,
            .needsApproval(changedProgram)
        )
    }
}

extension ShellRootSettings {
    fileprivate func principal(_ role: ShellWidgetPrincipal.Role) -> ShellWidgetPrincipal {
        ShellWidgetPrincipal(role: role, name: widget, source: source)
    }
}

extension ShellProviderApproval {
    fileprivate func withDigest(_ digest: String) -> ShellProviderApproval {
        ShellProviderApproval(principal: principal, command: command, sha256: digest)
    }
}
