// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog

extension CommunityStore {
    struct Done: Equatable {
        let text: String
        let recipes: [CommunityListing.ID]
        var leftover: CommunityListing.ID?
        var isUndo = false
    }

    func use() async {
        await use(draft)
    }

    func use(_ listing: CommunityListing) async {
        var one = CommunityDraft()
        one.toggle(listing)
        await use(one)
    }

    func add(_ listing: CommunityListing) async {
        guard !isWorking else { return }
        await catalog.requestReview([listing])
    }

    func open(app: CommunityListing) async {
        guard await catalog.openApp?(app.name) == true else {
            catalog.notice = "\(app.title) couldn’t open. Check that its files load."
            return
        }
    }

    func sponsor(_ sponsor: CommunitySponsor) async {
        do throws(CommunitySponsor.Doubt) {
            openPage(try await sponsor.confirmedPage(session: session))
        } catch {
            catalog.notice = switch error {
            case .newOwner: "This repository has a new owner. Choose Check Again under the three dots."
            case .unreachable: "GitHub didn’t confirm who gets the money. Try again in a few minutes."
            }
        }
    }

    func finish(_ review: CommunityCatalog.Review, approved: Set<CommunityListing.ID>) async {
        guard catalog.review?.id == review.id, !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        let wanted = pending
        pending = nil
        let outcomes = await catalog.install(review, approved: approved)
        var problems = review.failures.map { "\($0.listing.title) wasn’t added. \($0.message)" }
        for item in review.items {
            if case let .failed(message)? = outcomes[item.id] { problems.append("\(item.listing.title): \(message)") }
        }
        if !problems.isEmpty { catalog.notice = problems.joined(separator: "\n") }
        guard var ready = wanted else { return }
        let asked = Set(review.items.map(\.id)), failed = Set(review.failures.map(\.id))
        refuse(asked.filter { outcomes[$0] == nil })
        ready.keep { asked.contains($0) ? outcomes[$0] == .installed : !failed.contains($0) }
        guard ready.style == wanted?.style else { return }
        await place(ready)
    }

    func cancelReview() {
        pending = nil
        catalog.cancelReview()
    }

    var question: CommunityCatalog.Review? {
        guard let review = catalog.review else { return nil }
        return review.failures.isEmpty && !review.items.contains(where: \.needsApproval) ? nil : review
    }

    private func use(_ draft: CommunityDraft) async {
        guard !isWorking, catalog.confirmationSlotIsFree else { return }
        let picks = draft.picks.compactMap(catalog.listing)
        let partners = picks.compactMap(catalog.partner).filter(catalog.canInstall)
        let missing = picks.filter { !catalog.exists($0) } + partners
        guard !missing.isEmpty else {
            isApplying = true
            defer { isApplying = false }
            return await place(draft)
        }
        guard let review = await catalog.requestReview(missing) else { return }
        pending = draft
        guard review.failures.isEmpty, !review.items.contains(where: \.needsApproval) else { return }
        await finish(review, approved: [])
    }

    private func place(_ draft: CommunityDraft) async {
        let style = draft.style.flatMap(catalog.listing)
        var widgets = draft.widgets.compactMap(catalog.listing)
        let picks = [style].compactMap(\.self) + widgets
        guard picks.count == draft.picks.count, picks.allSatisfy(catalog.hasCopy) else {
            catalog.notice = "Something changed in the meantime. Look at your choices and try again."
            return
        }
        if !widgets.isEmpty, await !takesWidgets(style) {
            catalog.notice = "\(style?.title ?? "Your style") has no place for widgets. "
                + "They’re added, and wait for another style."
            widgets = []
        }
        guard style != nil || !widgets.isEmpty else { return drop(draft) }
        let names = ([style].compactMap(\.self) + widgets).map(\.title).formatted(.list(type: .and))
        let configuration = catalog.configuration, others = configuration.formulaConfirmation
        configuration.formulaConfirmation = editor.confirmation
        let isUsed = await editor.use(style?.name, adding: widgets.map(\.name), named: "Use \(names)")
        if configuration.formulaConfirmation === editor.confirmation { configuration.formulaConfirmation = others }
        guard isUsed else {
            catalog.notice = desktop.problem ?? "Your bar wasn’t changed."
            return
        }
        drop(draft)
        opened = nil
        done = Done(
            text: widgets.isEmpty ? "\(names) is in use." : widgets.count == 1 && style == nil
                ? "\(names) is on it." : "\(names) are on it.",
            recipes: widgets.compactMap(catalog.partner).filter { catalog.hasCopy(of: $0) && !catalog.isActive($0) }
                .map(\.id)
        )
    }
}
