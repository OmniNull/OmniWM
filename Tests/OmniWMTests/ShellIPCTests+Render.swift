// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMIPC
import XCTest

extension ShellIPCTests {
    func testRenderDrawsAWidgetOfTheSelectedStyleWhileTheBarIsOff() async throws {
        let fixture = try RenderFixture()
        let (width, height, painted) = (40, 20, 10)
        try fixture.write("return { profile = \"mine\" }", to: "shell.luau")
        try fixture.write("return { theme = \"paint\" }", to: "mine/shell.luau")
        try fixture.write("""
        return { light = { accent = "\(Paint.light.hex)" }, dark = { accent = "\(Paint.dark.hex)" } }
        """, to: "mine/themes/paint.luau")
        try fixture.write("""
        assert(omniwm.store.set("drawn", true))
        function render(ctx)
            return ui.stack{ w = \(width), h = \(height), align = "topLeading",
                ui.box{ w = \(painted), h = \(painted), align = "topLeading", fill = "accent" } }
        end
        """, to: "mine/widgets/box/init.luau")
        let file = fixture.picture("box")

        let result = try await fixture.render("box", to: file)

        XCTAssertEqual(result.points, IPCSize(width, height))
        XCTAssertEqual(result.pixels, IPCSize(width, height, scale: ShellSettingsPreview.widgetScale))
        XCTAssertEqual(result.problems, [])
        let picture = try Picture(file)
        XCTAssertEqual(picture.pixels, result.pixels)
        let paint = WMController.effectiveAppearanceUsesDarkAqua ? Paint.dark : .light
        XCTAssertEqual(picture.pixel(x: painted / 2, y: painted / 2), paint.opaque)
        XCTAssertEqual(picture.pixel(x: painted / 2, y: (painted + height) / 2).last, 0)
        XCTAssertEqual(picture.pixel(x: (painted + width) / 2, y: painted / 2).last, 0)
        XCTAssertNil(fixture.controller.workspaceBarManager.shellHost)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.shell.appendingPathComponent("store").path))
    }

    func testRenderDrawsThePopoutOverAnExistingPicture() async throws {
        let fixture = try RenderFixture()
        let (width, height) = (60, 30)
        try fixture.write("""
        function render(ctx) return ui.box{ w = 40, h = 20, fill = "\(Paint.light.hex)" } end
        function popout(ctx) return ui.box{ w = \(width), h = \(height), fill = "\(Paint.dark.hex)" } end
        """, to: "widgets/box/init.luau")
        let file = fixture.picture("box")
        _ = try await fixture.render("box", to: file)
        XCTAssertEqual(try Picture(file).pixel(x: 1, y: 1), Paint.light.opaque)

        let result = try await fixture.render("box", to: file, popout: true)

        XCTAssertEqual(result.points, IPCSize(width, height))
        let picture = try Picture(file)
        XCTAssertEqual(picture.pixels, IPCSize(width, height, scale: ShellSettingsPreview.widgetScale))
        XCTAssertEqual(picture.pixel(x: width / 2, y: height / 2), Paint.dark.opaque)
    }

    func testRenderNamesWhatStoppedTheDrawing() async throws {
        let fixture = try RenderFixture()
        let sources = [
            "broken": "function render(ctx)\n    error(\"broken on purpose\")\nend",
            "unfinished": "function render(ctx)\n    return ui.box{",
            "plain": "function render(ctx) return ui.box{ w = 10, h = 10 } end",
            "empty": "function render(ctx) return ui.box{ w = 0, h = 0 } end",
            "popout": "function popout(ctx) return ui.box{ w = 10, h = 10 } end"
        ]
        for (name, source) in sources {
            try fixture.write(source, to: "widgets/\(name)/init.luau")
        }
        try fixture.writeComponents(view: "compact", ["inner": "return nil", "torn": "return nil"])
        try fixture.write("return { views =", to: "widgets/torn/component.manifest.luau")
        let cases: [(widget: String, popout: Bool, message: String)] = [
            ("broken", false, "widgets/broken/init.luau:2: broken on purpose"),
            ("unfinished", false, "widgets/unfinished/init.luau:2:"),
            ("absent", false, "no widget named \"absent\" in the style \"\(ShellDefaults.profile)\""),
            ("plain", true, "\"plain\" has no popout"),
            ("popout", true, "does not define a render function"),
            ("widgets/plain", false, "\"widgets/plain\" is not the name of a widget"),
            ("empty", false, "\"empty\" draws nothing"),
            ("inner", false, "\"inner\" has no bar view"),
            ("torn", false, "torn/component.manifest.luau")
        ]
        for (widget, popout, message) in cases {
            let error = try await fixture.failure(widget, to: fixture.picture(widget), popout: popout)
            XCTAssertTrue(error.contains(message), error)
        }
    }

    func testRenderRefusesASelectedStyleThatDoesNotExist() async throws {
        let fixture = try RenderFixture()
        try fixture.write("return { profile = \"absent\" }", to: "shell.luau")
        try fixture.write("function render(ctx) return ui.box{ w = 10, h = 10 } end", to: "widgets/box/init.luau")

        let error = try await fixture.failure("box", to: fixture.picture("box"))

        XCTAssertEqual(error, ShellProfiles.problem(selecting: "absent", in: fixture.shell))
    }

    func testRenderNamesTheFolderItCannotWriteTo() async throws {
        let fixture = try RenderFixture()
        try fixture.write("function render(ctx) return ui.box{ w = 10, h = 10 } end", to: "widgets/box/init.luau")
        let missing = fixture.folder.appendingPathComponent("missing", isDirectory: true)
        let absent = try await fixture.failure("box", to: missing.appendingPathComponent("box.png"))
        XCTAssertTrue(absent.contains("The folder \(missing.path) does not exist"), absent)

        let locked = fixture.folder.appendingPathComponent("locked", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(
            at: locked,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o500]
        )
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        let refused = try await fixture.failure("box", to: locked.appendingPathComponent("box.png"))
        XCTAssertTrue(refused.contains(locked.lastPathComponent), refused)
    }

    func testRenderSucceedsAndListsMistakesThatDoNotStopTheDrawing() async throws {
        let fixture = try RenderFixture()
        let (font, note) = ("A font nobody installed", "almost drawn")
        let (picture, symbol) = ("absent.png", "no.such.symbol")
        try fixture.write("return { misspelt = true }", to: "shell.luau")
        try fixture.write("""
        function render(ctx)
            omniwm.log("\(note)")
            return ui.row{ ui.text{ text = "Drawn", font = "\(font)", colour = "accent" },
                ui.symbol{ name = "\(symbol)" }, ui.symbol{ name = "\(symbol)" },
                ui.image{ image = "\(picture)", w = 10, h = 10 } }
        end
        """, to: "widgets/label/init.luau")

        let result = try await fixture.render("label", to: fixture.picture("label"))

        let expected = ["misspelt", "colour", note, font, picture, symbol]
        XCTAssertEqual(result.problems.count, expected.count, result.problems.joined(separator: "\n"))
        for (problem, word) in zip(result.problems, expected) {
            XCTAssertTrue(problem.contains(word), problem)
        }
    }

    func testRenderStartsAWidgetLikeTheBarDoes() async throws {
        let fixture = try RenderFixture()
        let (width, height) = (40, 20)
        try fixture.write("""
        function trigger(ctx, event)
            if event.name == "reloaded" and event.source == "host" then ctx.state.width = \(width) end
        end
        function render(ctx) return ui.box{ w = ctx.state.width or 1, h = \(height), fill = "accent" } end
        """, to: "widgets/box/init.luau")

        let result = try await fixture.render("box", to: fixture.picture("box"))

        XCTAssertEqual(result.points, IPCSize(width, height))
        XCTAssertEqual(result.problems, [])
    }

    func testRenderWaitsForThePicturesOfAComponent() async throws {
        let fixture = try RenderFixture()
        let side = 10
        try fixture.writeComponents(view: "bar", ["badge": """
        return ui.image{ image = omniwm.asset("@self/dot.png"), w = \(side), h = \(side) }
        """])
        let source = fixture.picture("source")
        try fixture.write(
            "function render(ctx) return ui.box{ w = \(side), h = \(side), fill = \"\(Paint.light.hex)\" } end",
            to: "widgets/dot/init.luau"
        )
        _ = try await fixture.render("dot", to: source)
        try FileManager.default.copyItem(
            at: source, to: fixture.shell.appendingPathComponent("widgets/badge/dot.png")
        )
        let file = fixture.picture("badge")

        let result = try await fixture.render("badge", to: file)

        XCTAssertEqual(result.problems, [])
        XCTAssertEqual(try Picture(file).pixel(x: side / 2, y: side / 2), Paint.light.opaque)
    }

    func testRenderDrawsAnUnplacedBarComponentAndReportsItsError() async throws {
        let fixture = try RenderFixture()
        let (width, height) = (30, 12)
        try fixture.writeComponents(view: "bar", [
            "meter": "return ui.box{ w = \(width), h = \(height), fill = \"\(Paint.light.hex)\" }",
            "faulty": "error(\"no reading\")",
            "unfinished": "return ui.box{"
        ])
        let file = fixture.picture("meter")

        let result = try await fixture.render("meter", to: file)

        XCTAssertEqual(result.points, IPCSize(width, height))
        XCTAssertEqual(result.problems, [])
        XCTAssertEqual(try Picture(file).pixel(x: width / 2, y: height / 2), Paint.light.opaque)
        for (name, message) in [("faulty", "no reading"), ("unfinished", "widgets/unfinished/component.luau:1:")] {
            let error = try await fixture.failure(name, to: fixture.picture(name))
            XCTAssertTrue(error.contains(message), error)
        }
    }

    func testRenderDrawsTheIslandRootWithItsSizeAndWorkingComponents() async throws {
        let fixture = try RenderFixture()
        let (width, height, painted) = (120, 40, 10)
        try fixture.write("""
        return { profiles = { default = { island = {
            root = "ribbon", width = \(width), height = \(height),
            components = {
                { id = "dot", widget = "dot" }, { id = "faulty", widget = "faulty" },
                { id = "unfinished", widget = "unfinished" },
            },
        } } } }
        """, to: "shell.luau")
        try fixture.write("""
        function render(ctx)
            local size = ctx.data.island.size
            return ui.row{ w = size.w, h = size.h,
                ui.component{ id = "dot", view = "compact" }, ui.component{ id = "faulty", view = "compact" },
                ui.component{ id = "unfinished", view = "compact" } }
        end
        return nil
        """, to: "widgets/ribbon/init.luau")
        try fixture.writeComponents(view: "compact", [
            "dot": "return ui.box{ w = \(painted), h = \(height), fill = \"\(Paint.light.hex)\" }",
            "faulty": "error(\"no reading\")",
            "unfinished": "return ui.box{"
        ])
        let file = fixture.picture("ribbon")

        let result = try await fixture.render("ribbon", to: file)

        XCTAssertEqual(result.points, IPCSize(width, height))
        XCTAssertEqual(try Picture(file).pixel(x: painted / 2, y: height / 2), Paint.light.opaque)
        XCTAssertEqual(result.problems.count, 2, result.problems.joined(separator: "\n"))
        XCTAssertTrue(result.problems.first?.contains("widgets/unfinished/component.luau:1:") == true)
        XCTAssertTrue(result.problems.last?.contains("no reading") == true)
    }

    func testRenderGivesADisplaySizedIslandTheSampleDisplayWithinThePictureLimit() async throws {
        let fixture = try RenderFixture()
        try fixture.write("""
        return { profiles = { default = { island = { root = "ribbon", sizing = "display" } } } }
        """, to: "shell.luau")
        try fixture.write("""
        function render(ctx) return ui.box{ w = ctx.data.island.size.w, h = ctx.data.island.size.h } end
        """, to: "widgets/ribbon/init.luau")

        let result = try await fixture.render("ribbon", to: fixture.picture("ribbon"))

        let request = fixture.request()
        let display = try ShellSettingsPreview.islandData(for: request, config: XCTUnwrap(request.config.island)).size
        XCTAssertEqual(result.points, IPCSize(width: display.width, height: display.height))
        let pixels = try XCTUnwrap(result.pixels)
        XCTAssertLessThanOrEqual(pixels.width * pixels.height, Double(ShellSettingsPreviewResolution.maximumPixels))
    }

    func testWidgetPicturesUseTheColoursOfTheirPlace() async throws {
        let fixture = try RenderFixture()
        try fixture.write("return { profiles = { default = { theme = \"paint\" } } }", to: "shell.luau")
        try fixture.write("""
        return { light = { accent = "\(Paint.light.hex)" }, dark = { accent = "\(Paint.dark.hex)" } }
        """, to: "themes/paint.luau")
        try fixture.write("""
        function render(ctx) return ui.box{ w = 10, h = 10, fill = "accent" } end
        popout = render
        """, to: "widgets/box/init.luau")
        for (dark, solidBlack, popout, paint) in [
            (false, false, false, Paint.light), (true, false, false, .dark),
            (false, true, false, .dark), (false, true, true, .light)
        ] {
            let drawn = try await ShellSettingsPreview.widgetImage(
                "box", popout: popout, request: fixture.request(dark: dark, solidBlack: solidBlack)
            )
            let picture = try Picture(XCTUnwrap(drawn.picture?.image))
            XCTAssertEqual(picture.pixel(x: 5, y: 5), paint.opaque, "\(dark) \(solidBlack) \(popout)")
        }
    }

    func testRenderFindsTheSharedLibrariesBeforeTheBarEverRan() async throws {
        let fixture = try RenderFixture()
        try fixture.write("""
        local look = require("../lib/look")
        function render(ctx) return ui.symbol{ name = look.batterySymbol(100, false) } end
        """, to: "widgets/cell/init.luau")
        let library = fixture.shell.appendingPathComponent("\(ShellDefaults.profile)/lib/look.luau")
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.path))

        let result = try await fixture.render("cell", to: fixture.picture("cell"))

        XCTAssertEqual(result.problems, [])
    }

    func testRenderRequestsNeedAWidgetAndTheFullPathOfAPicture() async throws {
        let fixture = try RenderFixture()
        for (widget, path) in [
            ("", "/box.png"), ("box", "box.png"), ("box", "/box.jpg"), ("box", "/box"), ("box", "/.png")
        ] {
            let request = IPCShellRequest.render(widget: widget, path: path, popout: false)
            XCTAssertFalse(request.isValid, path)
            let response = await IPCApplicationBridge.shellResponse(
                for: request, id: widget, controller: fixture.controller
            )
            XCTAssertEqual(response.code, .invalidArguments, path)
            XCTAssertNil(response.result, path)
        }
        XCTAssertTrue(IPCShellRequest.render(widget: "box", path: "/Pictures/Box.PNG", popout: true).isValid)
        let withoutPopout = Data(#"{"name":"render","widget":"box","path":"/box.png"}"#.utf8)
        XCTAssertEqual(
            try JSONDecoder().decode(IPCShellRequest.self, from: withoutPopout),
            .render(widget: "box", path: "/box.png", popout: false)
        )
    }
}

private struct Paint {
    static let light = Paint(red: 0xCE, green: 0x70, blue: 0x44)
    static let dark = Paint(red: 0x30, green: 0x60, blue: 0xC0)

    let red: Int
    let green: Int
    let blue: Int

    var hex: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    var opaque: [Int] {
        [red, green, blue, Int(UInt8.max)]
    }
}

private struct Picture {
    private let bitmap: NSBitmapImageRep

    init(_ file: URL) throws {
        bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: file)))
    }

    init(_ image: CGImage) throws {
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        bitmap = try XCTUnwrap(png.flatMap(NSBitmapImageRep.init(data:)))
    }

    var pixels: IPCSize {
        IPCSize(bitmap.pixelsWide, bitmap.pixelsHigh)
    }

    func pixel(x: Int, y: Int) -> [Int] {
        var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        let scale = Int(ShellSettingsPreview.widgetScale)
        bitmap.getPixel(&samples, atX: x * scale, y: y * scale)
        return samples
    }
}

@MainActor
private struct RenderFixture {
    let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMShellRenderTests")
    let folder = TestTemporaryDirectory.make(prefix: "OmniWMShellRenderPictures")

    init() throws {
        controller.settings.workspaceBar.enabled = false
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    var shell: URL {
        controller.workspaceBarManager.shellConfiguration.shellDirectory
    }

    func picture(_ name: String) -> URL {
        folder.appendingPathComponent("\(name).png")
    }

    func write(_ source: String, to path: String) throws {
        let file = shell.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(source.utf8).write(to: file)
    }

    func writeComponents(view: String, _ bodies: [String: String]) throws {
        for (name, body) in bodies {
            try write("return { views = { \"\(view)\" } }", to: "widgets/\(name)/component.manifest.luau")
            try write(
                "return { views = { \(view) = function(ctx) \(body) end } }", to: "widgets/\(name)/component.luau"
            )
        }
    }

    func request(dark: Bool = false, solidBlack: Bool = false) -> ShellSettingsPreview.Request {
        var style = ShellBarStyle()
        style.solidBlack = solidBlack
        return .init(
            config: ShellConfig.resolve(shellDirectory: shell), surface: .bar, style: style,
            scale: ShellSettingsPreview.widgetScale, dark: dark, fullWidth: false, sourceGeneration: 0
        )
    }

    func render(
        _ widget: String, to file: URL, popout: Bool = false, line: UInt = #line
    ) async throws -> IPCShellRenderResult {
        let (response, result) = try await respond(widget, to: file, popout: popout, line: line)
        XCTAssertNil(result.error, line: line)
        XCTAssertEqual(response.status, .executed, line: line)
        return result
    }

    func failure(
        _ widget: String, to file: URL, popout: Bool = false, line: UInt = #line
    ) async throws -> String {
        let (response, result) = try await respond(widget, to: file, popout: popout, line: line)
        XCTAssertFalse(response.ok, line: line)
        XCTAssertEqual(response.code, .renderFailed, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), line: line)
        return try ([XCTUnwrap(result.error, line: line)] + result.problems).joined(separator: "\n")
    }

    private func respond(
        _ widget: String, to file: URL, popout: Bool, line: UInt
    ) async throws -> (IPCResponse, IPCShellRenderResult) {
        let response = await IPCApplicationBridge.shellResponse(
            for: .render(widget: widget, path: file.path, popout: popout), id: widget, controller: controller
        )
        XCTAssertEqual(response.kind, .shell, line: line)
        let result: IPCShellRenderResult? = if case let .shellRender(result)? = response.result?.payload {
            result
        } else {
            nil
        }
        return try (response, XCTUnwrap(result, line: line))
    }
}

extension IPCSize {
    fileprivate init(_ width: Int, _ height: Int, scale: CGFloat = 1) {
        self.init(width: Double(width) * scale, height: Double(height) * scale)
    }
}
