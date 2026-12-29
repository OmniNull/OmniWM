// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import ScreenCaptureKit
import SwiftUI
import Vision
import XCTest

#if OMNIWM_LIVE_CHECKS

    extension SettingsUIRenderTests {
        private struct CaptureRequest {
            let windowClass: WindowClass
            let appearance: NSAppearance
            let section: SettingsSection?
            let name: String
            let editorFormAnchor: String?
        }

        func render<Content: View>(
            _ content: Content, fixture: Fixture, windowClass: WindowClass, section: SettingsSection? = nil,
            name: String, requiredText: [String], requiredObservations: [String] = [],
            forbiddenText: [String] = [], editorFormAnchor: String? = nil,
            beforeCapture: (@MainActor (CGFloat) async throws -> Void)? = nil
        ) async throws {
            let appearance = try XCTUnwrap(NSAppearance(named: windowClass.dark ? .darkAqua : .aqua))
            let originalAppearance = NSApp.appearance
            let originalActivationPolicy = NSApp.activationPolicy()
            XCTAssertTrue(NSApp.setActivationPolicy(.accessory))
            NSApp.appearance = appearance
            defer { NSApp.appearance = originalAppearance
                _ = NSApp.setActivationPolicy(originalActivationPolicy)
            }
            let hostingController = NSHostingController(
                rootView: content
                    .environment(\.locale, Locale(identifier: "en"))
                    .environment(\.colorScheme, windowClass.dark ? .dark : .light)
                    .transaction { $0.animation = nil }
            )
            let window = NSWindow(contentViewController: hostingController)
            window.styleMask = [.titled, .closable, .resizable]
            window.title = "OmniWM Settings"
            window.animationBehavior = .none
            window.hasShadow = false
            window.setContentSize(windowClass.size)
            window.isReleasedWhenClosed = false
            window.appearance = appearance
            let hosting = hostingController.view
            defer { window.contentViewController = nil
                window.close()
            }
            let request = CaptureRequest(
                windowClass: windowClass, appearance: appearance, section: section, name: name,
                editorFormAnchor: editorFormAnchor
            )
            try await present(
                window,
                hosting: hosting,
                fixture: fixture,
                request: request,
                beforeCapture: beforeCapture
            )
            let bitmap = try await capture(window)
            XCTAssertEqual(bitmap.pixelsWide, Int(windowClass.size.width * window.backingScaleFactor), name)
            XCTAssertEqual(bitmap.pixelsHigh, Int(windowClass.size.height * window.backingScaleFactor), name)
            try assertLabels(
                bitmap, request: request, requiredText: requiredText,
                requiredObservations: requiredObservations, forbiddenText: forbiddenText
            )
            try checkImage(bitmap, name: name)
            withExtendedLifetime(window) {}
        }

        private func present(
            _ window: NSWindow, hosting: NSView, fixture: Fixture, request: CaptureRequest,
            beforeCapture: (@MainActor (CGFloat) async throws -> Void)?
        ) async throws {
            let appearance = request.appearance
            let windowClass = request.windowClass
            window.center()
            window.orderBack(nil)
            hosting.layoutSubtreeIfNeeded()
            await fixture.controller.workspaceBarManager.shellConfiguration.flush()
            await display(window, appearance: appearance)
            await fixture.controller.workspaceBarManager.shellConfiguration.flush()
            try await preparePreviews(
                fixture: fixture, section: request.section, dark: windowClass.dark, scale: window.backingScaleFactor
            )
            try await beforeCapture?(window.backingScaleFactor)
            if request.section == .styles {
                let configuration = fixture.controller.workspaceBarManager.shellConfiguration
                let revision = configuration.revision
                NotificationCenter.default.post(name: .shellWidgetsDidChange, object: nil)
                await display(window, appearance: appearance)
                await configuration.flush()
                XCTAssertEqual(configuration.revision, revision, "Widget runtime status must preserve preview identity")
            }
            let currentSize = window.contentRect(forFrameRect: window.frame).size
            let layoutSize = window.contentLayoutRect.size
            window.setContentSize(CGSize(
                width: currentSize.width + windowClass.size.width - layoutSize.width,
                height: currentSize.height + windowClass.size.height - layoutSize.height
            ))
            window.center()
            hosting.layoutSubtreeIfNeeded()
            await display(window, appearance: appearance)
            let viewport = hosting.convert(window.contentLayoutRect, from: nil)
            XCTAssertEqual(viewport.size, windowClass.size, request.name)
            if let editorFormAnchor = request.editorFormAnchor {
                try positionEditorForm(in: hosting, revealing: editorFormAnchor)
                await display(window, appearance: appearance)
            }
        }

        private func assertLabels(
            _ bitmap: NSBitmapImageRep, request: CaptureRequest, requiredText: [String],
            requiredObservations: [String], forbiddenText: [String]
        ) throws {
            let name = request.name
            let renderedImage = try XCTUnwrap(bitmap.cgImage)
            var texts = try recognizedText(in: renderedImage)
            XCTAssertFalse(texts.isEmpty, "\(name): no native content was produced")
            var renderedText = normalizedText(texts.joined(separator: " "))
            if request.section == .styles, requiredText.contains(where: { !renderedText.contains(normalizedText($0)) })
                || !containsObservations(requiredObservations, in: texts)
            {
                let detail = try XCTUnwrap(renderedImage.cropping(to: CGRect(
                    x: bitmap.pixelsWide / 4, y: 0, width: bitmap.pixelsWide * 3 / 4, height: bitmap.pixelsHigh
                )))
                texts += try recognizedText(in: detail)
                renderedText = normalizedText(texts.joined(separator: " "))
            }
            for text in requiredText {
                XCTAssertTrue(
                    renderedText.contains(normalizedText(text)),
                    "\(name): missing \(text); rendered \(texts)"
                )
            }
            XCTAssertTrue(
                containsObservations(requiredObservations, in: texts),
                "\(name): missing labels \(requiredObservations); rendered \(texts)"
            )
            for text in forbiddenText {
                XCTAssertFalse(
                    renderedText.contains(normalizedText(text)),
                    "\(name): unexpected \(text); rendered \(texts)"
                )
            }
        }

        private func checkImage(_ bitmap: NSBitmapImageRep, name: String) throws {
            var colors: Set<Int> = []
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: max(1, bitmap.pixelsHigh / 32)) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: max(1, bitmap.pixelsWide / 32)) {
                    if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                        let red = Int((color.redComponent * 255).rounded())
                        let green = Int((color.greenComponent * 255).rounded())
                        let blue = Int((color.blueComponent * 255).rounded())
                        colors.insert(red << 16 | green << 8 | blue)
                    }
                }
            }
            XCTAssertGreaterThan(colors.count, 4, "\(name): the rendered image is empty or uniform")
            if let path = ProcessInfo.processInfo.environment["OMNIWM_SETTINGS_SNAPSHOTS"] {
                let directory = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: directory.appendingPathComponent(name + ".png"))
            }
        }

        private func positionEditorForm(in hosting: NSView, revealing label: String) throws {
            func scrollViews(in view: NSView) -> [NSScrollView] {
                let current = (view as? NSScrollView).map { [$0] } ?? []
                return current + view.subviews.flatMap { scrollViews(in: $0) }
            }
            let forms = scrollViews(in: hosting).filter { view in
                (view.documentView?.bounds.height ?? 0) > view.contentView.bounds.height
            }
            let scroll = try XCTUnwrap(forms.max { $0.bounds.width < $1.bounds.width }, "Missing scrollable editor")
            let document = try XCTUnwrap(scroll.documentView)
            let bounds = document.bounds
            let bitmap = try XCTUnwrap(document.bitmapImageRepForCachingDisplay(in: bounds))
            document.cacheDisplay(in: bounds, to: bitmap)
            let target = normalizedText(label)
            let matches = try recognizedLines(in: XCTUnwrap(bitmap.cgImage)).filter { line in
                normalizedText(line.text).contains(target)
            }
            let line = try XCTUnwrap(matches.max { $0.box.midY < $1.box.midY }, "Missing editor row: \(label)")
            let y = bounds.minY + (document.isFlipped ? 1 - line.box.midY : line.box.midY) * bounds.height
            let clip = scroll.contentView
            let offset = min(max(bounds.minY, y - clip.bounds.height / 2), bounds.maxY - clip.bounds.height)
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: offset))
            scroll.reflectScrolledClipView(clip)
            XCTAssertTrue((scroll.documentVisibleRect.minY ... scroll.documentVisibleRect.maxY).contains(y))
        }

        private func preparePreviews(
            fixture: Fixture, section: SettingsSection?, dark: Bool, scale: CGFloat
        ) async throws {
            guard section == .styles else { return }
            let configuration = fixture.controller.workspaceBarManager.shellConfiguration
            let profiles = configuration.profiles
            for profile in profiles {
                let config = try await configuration.previewConfig(profile: profile)
                if config.leading.isEmpty, config.center.isEmpty, config.trailing.isEmpty {
                    XCTAssertNotNil(config.island, profile)
                    continue
                }
                _ = try await ShellSettingsPreview.cachedImage(for: .init(
                    config: config, surface: .bar,
                    style: ShellSettingsPreview.style(settings: fixture.settings.workspaceBar, config: config),
                    scale: scale, dark: dark,
                    fullWidth: config.barOverride?.settings.fullWidth ?? fixture.settings.workspaceBar.fullWidth,
                    sourceGeneration: configuration.sourceGeneration
                ))
            }
        }

        func requireNativeRendering() throws {
            _ = try XCTUnwrap(CGPreflightScreenCaptureAccess() ? true : nil, "Screen Recording permission is required")
        }

        private func recognizedText(in image: CGImage) throws -> [String] {
            try recognizedLines(in: image).map(\.text)
        }

        private func recognizedLines(in image: CGImage) throws -> [(text: String, box: CGRect)] {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US"]
            request.usesLanguageCorrection = true
            request.customWords = ["OmniWM", "Niri", "Dwindle", "Luau", "OmniShell"]
            try VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first.map { ($0.string, observation.boundingBox) }
            }
        }

        private func containsObservations(_ required: [String], in texts: [String]) -> Bool {
            let observations = Set(texts.map(normalizedText))
            let labels = required.map(normalizedText)
            func matches(_ remaining: ArraySlice<String>) -> Bool {
                if remaining.isEmpty { return true }
                return remaining.indices.contains { end in
                    observations.contains(remaining[...end].joined(separator: " ")) && matches(remaining[(end + 1)...])
                }
            }
            return matches(labels[...])
        }

        private func normalizedText(_ text: String) -> String {
            text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }.joined(separator: " ")
        }

        func display(_ window: NSWindow, appearance: NSAppearance) async {
            await withCheckedContinuation { continuation in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                CATransaction.setCompletionBlock { continuation.resume() }
                appearance.performAsCurrentDrawingAppearance {
                    NSApp.updateWindows()
                    window.contentView?.layoutSubtreeIfNeeded()
                    window.display()
                }
                CATransaction.commit()
                CATransaction.flush()
            }
        }

        private func capture(_ window: NSWindow) async throws -> NSBitmapImageRep {
            let content = try await SCShareableContent.currentProcess
            let captureWindow = try XCTUnwrap(content.windows.first { Int($0.windowID) == window.windowNumber })
            let configuration = SCStreamConfiguration()
            let scale = window.backingScaleFactor
            configuration.width = Int(window.frame.width * scale)
            configuration.height = Int(window.frame.height * scale)
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = true
            configuration.shouldBeOpaque = true
            let filter = SCContentFilter(desktopIndependentWindow: captureWindow)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            let layout = window.contentLayoutRect
            let crop = CGRect(
                x: layout.minX * scale, y: (window.frame.height - layout.maxY) * scale,
                width: layout.width * scale, height: layout.height * scale
            )
            return NSBitmapImageRep(cgImage: try XCTUnwrap(image.cropping(to: crop)))
        }
    }
#endif
