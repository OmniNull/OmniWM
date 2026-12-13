// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellDesktopServices {
    func deliver(
        _ submissions: borrowing [ShellDesktopSubmission],
        package: ShellWidgetPackage,
        requiresCurrentOrigin: Bool = true,
        source: (ShellDesktopOrigin) -> ShellDesktopSource?,
        anchor: @escaping @MainActor (ShellDesktopOrigin, ShellDesktopAnchorResolution) -> ShellDesktopAnchor?,
        linkAccess: LinkAccess? = nil
    ) {
        for index in submissions.indices {
            let submission = submissions[index]
            let origin = submission.origin
            let source = origin.flatMap(source)
            if requiresCurrentOrigin, origin != nil, source == nil {
                Self.refuse(submission, in: package)
                continue
            }
            let bridge = ShellDesktopResourceBridge(admit: { id, values in
                try await package.admitResources(values, owner: id.owner, component: submission.component)
            }, retireIDs: { owner, ids in
                await package.retireResourceIDs(ids, owner: owner)
            })
            let resolveAnchor: (@MainActor () async throws -> ShellDesktopAnchor)?
            if let locator = submission.request.anchor, let origin {
                resolveAnchor = { [weak package] in
                    guard let package else { throw ShellResourceFailure("source_surface_unavailable") }
                    let resolution = try await package.resolveDesktopAnchor(
                        locator, owner: submission.request.id.owner, origin: origin
                    )
                    guard let result = anchor(origin, resolution)
                    else { throw ShellResourceFailure("anchor_unavailable") }
                    return result
                }
            } else { resolveAnchor = nil }
            perform(
                submission.request, ledger: package.services, bridge: bridge, source: source,
                resolveAnchor: resolveAnchor, registered: true, clicked: submission.clicked,
                consent: submission.consent, sourceID: requiresCurrentOrigin ? origin?.sourceID : nil,
                linkAccess: linkAccess
            )
        }
    }

    static func refuse(_ submission: borrowing ShellDesktopSubmission, in package: ShellWidgetPackage) {
        package.services.complete(ShellServiceCompletion(
            id: submission.request.id,
            payload: ShellDesktopResult(error: "source_surface_unavailable").payload
        ))
    }
}
