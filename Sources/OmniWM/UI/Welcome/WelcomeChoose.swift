// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeChoose: View {
    let current: WelcomeProfile?
    var problem: String?
    let choose: (WelcomeProfile) -> Void
    let quickSetup: () -> Void
    let skip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var hasOpened = false
    @State private var isReady = false
    @State private var showing = 0

    static let size = NSSize(width: 1_120, height: 640)
    private static let pause: Duration = .milliseconds(900)
    private static let opening = Animation.spring(duration: 0.75, bounce: 0.12)

    var body: some View {
        VStack(spacing: 0) {
            WelcomeTitleBar {
                Button(action: quickSetup) { Label("Quick Setup…", systemImage: "bolt") }
                    .buttonStyle(.omniGlass)
            }
            .overlay { WelcomeSteps(current: .choose) }
            VStack(spacing: 6) {
                Text("How should your windows make room?").font(.system(size: 26, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Watch Calendar open beside a story and a photo.").font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 10)
            HStack(alignment: .top, spacing: 26) {
                option(
                    .fit, "Fit them all", "The photo makes room for Calendar. All three stay in view.",
                    button: "Use Splits", profile: .tiling
                )
                option(
                    .keep, "Keep their width", "The story slides to the left. Move back to see it.",
                    button: "Use Scrolling Columns", profile: .scrolling
                )
            }
            .padding(.top, 26)
            Spacer(minLength: 12)
            Divider()
            ZStack {
                HStack {
                    Button("Skip Setup", action: skip).buttonStyle(.link)
                    Spacer()
                    if let problem {
                        Text(problem).foregroundStyle(.orange).lineLimit(2).frame(maxWidth: 400, alignment: .trailing)
                    } else {
                        Text("Only sample windows move here.").foregroundStyle(.secondary)
                    }
                }
                Button { showing += 1 } label: { Label("Try Again", systemImage: "arrow.counterclockwise") }
                    .buttonStyle(.omniGlass)
            }
            .font(.system(size: 13))
            .padding(.top, 14)
        }
        .padding(EdgeInsets(top: 0, leading: 30, bottom: 20, trailing: 30))
        .frame(width: Self.size.width, height: Self.size.height)
        .task(id: showing) { await play() }
    }

    private func option(
        _ way: WelcomeSampleDesktop.Way, _ title: String, _ detail: String, button: String, profile: WelcomeProfile
    ) -> some View {
        VStack(spacing: 0) {
            WelcomeSampleDesktop(way: way, hasOpened: hasOpened, ready: isReady)
            Text(title).font(.system(size: 18, weight: .semibold)).padding(.top, 18)
            Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 4)
            Button { choose(profile) } label: {
                Label(button, systemImage: "checkmark").labelStyle(WelcomeChoiceLabel(isChosen: current == profile))
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity)
    }

    private func play() async {
        await SettingsPictureLibrary.preparation?.value
        isReady = true
        guard !reducesMotion else {
            hasOpened = true
            return
        }
        withTransaction(Transaction(animation: nil)) { hasOpened = false }
        do {
            try await Task.sleep(for: Self.pause)
        } catch {
            return
        }
        withAnimation(Self.opening) { hasOpened = true }
    }
}

private struct WelcomeChoiceLabel: LabelStyle {
    let isChosen: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            if isChosen { configuration.icon }
            configuration.title.fontWeight(.semibold)
        }
    }
}

struct WelcomeTitleBar<Trailing: View>: View {
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: OmniWMBrandMark.statusItemImage(pointSize: 24)).renderingMode(.template)
                .foregroundStyle(SettingsTint.coral.color)
                .accessibilityHidden(true)
            Text("Welcome to OmniWM").font(.system(size: 14, weight: .semibold))
            Spacer()
            trailing
        }
        .padding(.leading, 54)
        .frame(height: 60)
    }
}
