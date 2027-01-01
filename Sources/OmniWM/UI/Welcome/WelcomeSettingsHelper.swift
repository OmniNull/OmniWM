// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeSettingsHelper: View {
    static let size = NSSize(width: 440, height: 430)

    let guide: PrivacyGuide
    var wayOut: String
    let leave: () -> Void
    let check: () -> Void
    let open: () -> Void
    let restart: () -> Void

    @State private var showsHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(guide.eyebrow, systemImage: "gearshape").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tint)
            Text(guide.title).font(.system(size: 22, weight: .bold)).accessibilityAddTraits(.isHeader)
            if let reason = guide.reason { Text(reason).font(.system(size: 14)) }
            ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if guide.steps.count > 1 {
                        Text("\(index + 1)").font(.system(size: 12, weight: .bold)).frame(width: 22, height: 22)
                            .background(.tint.opacity(0.18), in: .circle)
                    }
                    Text(LocalizedStringKey(step)).font(.system(size: 14))
                }
            }
            if !guide.needsRestart {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for macOS. This page goes on by itself.")
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 16) {
                Button(wayOut, action: leave).buttonStyle(.link)
                if guide.needsRestart {
                    Spacer(minLength: 0)
                    WelcomeMainButton(title: PrivacyGuide.restartTitle, action: restart)
                } else {
                    Button("Nothing happens?") { showsHelp = true }.buttonStyle(.link)
                        .popover(isPresented: $showsHelp) { help }
                    Spacer(minLength: 0)
                    WelcomeMainButton(title: "Open System Settings", action: open)
                }
            }
            .font(.system(size: 12))
        }
        .padding(EdgeInsets(top: 48, leading: 26, bottom: 24, trailing: 26))
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }

    private var missing: String {
        guard let recent = PrivacyPage.text(.recentlyRequested) else {
            return "Click the plus sign at the list and choose OmniWM."
        }
        return "Click the plus sign at the list and look under “\(recent)”, or choose OmniWM from your apps."
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("OmniWM isn’t in the list?").fontWeight(.semibold)
            Text(missing).foregroundStyle(.secondary)
            Button("Show OmniWM in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
            Text("It’s on, but this page keeps waiting?").fontWeight(.semibold)
            Text(
                "Turn it off and on again. If that doesn’t help, quit OmniWM and open it again. Your choices are kept."
            )
            .foregroundStyle(.secondary)
            Button("Check Again") {
                showsHelp = false
                check()
            }
        }
        .font(.system(size: 13))
        .fixedSize(horizontal: false, vertical: true)
        .padding(18)
        .frame(width: 320, alignment: .leading)
    }
}

struct PrivacyGuide {
    static let restartTitle = "Restart OmniWM"
    private static let turnOn = "In System Settings, turn on **OmniWM** under"
    private static let restart = "If macOS wants to quit and reopen OmniWM, let it. It keeps your choices and goes on from here."

    let eyebrow: String
    let title: String
    var reason: String?
    let steps: [String]
    var needsRestart = false

    private init(restartFor page: PrivacyPage, eyebrow: String) {
        self.eyebrow = eyebrow
        title = "One restart and it’s on"
        reason = "“\(page.name)” is on now. macOS only hands it to OmniWM when OmniWM starts again."
        steps = ["OmniWM keeps your choices and goes on from here."]
        needsRestart = true
    }

    init(
        for feature: FeatureAccess, answer: PrivacyAnswer = .unknown,
        questionsBlocked: Bool = PrivacyAccess.questionsAreBlocked
    ) {
        guard answer != .afterRestart else {
            self.init(restartFor: feature.page, eyebrow: feature.title)
            return
        }
        self.init(turningOn: feature, questionsBlocked: questionsBlocked)
    }

    private init(turningOn feature: FeatureAccess, questionsBlocked: Bool) {
        eyebrow = feature.title
        title = "Turn on OmniWM"
        let page = feature.page.name
        let plus = "lick the **plus sign** and choose **OmniWM** from your apps. If it’s already listed, turn it on."
        guard feature == .notifications else {
            let hasPlus = questionsBlocked && feature.way(questionsBlocked: true) == .settings
            steps = [
                hasPlus ? "In System Settings under **\(page)**, c\(plus)" : "\(Self.turnOn) **\(page)**.", Self.restart
            ]
            return
        }
        guard let bypass = PrivacyPage.text(.bypassProtections), let confirm = PrivacyPage.text(.confirm),
              let allow = PrivacyPage.text(.turnOnFullDiskAccess)
        else {
            steps = ["In System Settings under **\(page)**, c\(plus)", Self.restart]
            return
        }
        steps = [
            "In System Settings, click **\(page)** in the list.", "C\(plus)",
            "Choose **\(bypass)**, click **\(confirm)** beside each point, then **\(allow)**.",
            "If macOS wants to reopen OmniWM, let it."
        ]
    }

    init(for stage: LaunchPermissionsModel.Stage) {
        guard stage != .afterRestart else {
            self.init(restartFor: .inputMonitoring, eyebrow: "Needed to start")
            return
        }
        self.init(needing: stage)
    }

    private init(needing stage: LaunchPermissionsModel.Stage) {
        eyebrow = "Needed to start"
        switch stage {
        case .someApps:
            title = "Only some apps are allowed"
            reason = "OmniWM arranges the windows of all your apps, so it needs every one of them."
            steps = [
                "In System Settings, click **ⓘ** beside OmniWM.",
                "Turn on **\(PrivacyPage.text(.entireMac) ?? "Control Your Entire Mac and All Apps")**."
            ]
        case .shortcutsBlocked:
            title = "Shortcuts are still blocked"
            reason = "OmniWM can move windows now, but macOS keeps it from hearing your keys."
            steps = ["\(Self.turnOn) **\(PrivacyPage.inputMonitoring.name)**."]
        default:
            title = "Turn on OmniWM"
            let first = "\(Self.turnOn) **\(PrivacyPage.windowControl.name)**."
            guard let all = PrivacyPage.text(.overrideProtections), let some = PrivacyPage.text(.chooseApps),
                  let review = Self.review(PrivacyPage.text(.allowOverride))
            else {
                steps = [first, "Confirm it with your password or Touch ID."]
                return
            }
            steps = [
                first, "If macOS asks, choose **\(all)**. With **\(some)**, OmniWM can’t arrange the others.", review
            ]
        }
    }

    private static func review(_ allow: String?) -> String? {
        guard let allow, let confirm = PrivacyPage.text(.confirm) else { return nil }
        return "Read each point and click **\(confirm)** beside it, then click **\(allow)**."
    }
}
