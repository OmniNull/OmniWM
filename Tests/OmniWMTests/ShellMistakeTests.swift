// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import OmniWMScriptHost
import OmniWMShellCore
import XCTest

final class ShellMistakeTests: XCTestCase {
    private typealias Script = ShellScriptHostTests.Script

    private let hostNames: Set = ["kind", "axis", "id", "view", "props"]

    private func render(_ element: String) throws -> Script {
        let script = try Script("function render(ctx) return \(element) end")
        XCTAssertEqual(script.render().status, OMNI_OK, "\(element): \(script.message)")
        return script
    }

    private func problems(_ element: String) throws -> [String] {
        let script = try render(element)
        return withExtendedLifetime(script) { ShellVM.problems(in: script.vm) }
    }

    func testAnUnknownPropertyIsReportedWithTheClosestName() throws {
        for (element, plain, problem) in [
            (
                "ui.text{ key = \"title\", text = \"Hi\", colour = \"accent\" }",
                "ui.text{ key = \"title\", text = \"Hi\" }",
                "ui.text \"title\": \"colour\" is not a property. Did you mean \"color\"?"
            ),
            (
                "ui.symbol{ name = \"clock\", wieght = \"bold\" }", "ui.symbol{ name = \"clock\" }",
                "ui.symbol: \"wieght\" is not a property. Did you mean \"weight\"?"
            ),
            (
                "ui.box{ onclick = \"volume mute\" }", "ui.box{}",
                "ui.box: \"onclick\" is not a property. Did you mean \"onClick\"?"
            ),
            ("ui.row{ sparkle = 3 }", "ui.row{}", "ui.row: \"sparkle\" is not a property.")
        ] {
            let script = try render(element)
            XCTAssertEqual(ShellVM.problems(in: script.vm), [problem])
            XCTAssertEqual(script.output, try render(plain).output, element)
        }
    }

    func testAPropertyThatDoesNothingOnItsElementNamesTheOnesItWorksOn() throws {
        for (element, problem) in [
            (
                "ui.text{ key = \"title\", text = \"Hi\", multiline = true }",
                "ui.text \"title\": \"multiline\" does nothing here. It works on ui.input."
            ),
            (
                "ui.box{ maxWidth = 40 }",
                "ui.box: \"maxWidth\" does nothing here. It works on ui.text, and on ui.row with marquee = true."
            ),
            (
                "ui.row{ maxWidth = 40 }",
                "ui.row: \"maxWidth\" does nothing here. It works on ui.text, and on ui.row with marquee = true."
            ),
            ("ui.stack{ gap = 8 }", "ui.stack: \"gap\" does nothing here. It works on ui.row, ui.column and ui.box."),
            (
                "ui.stack{ stretch = true }",
                "ui.stack: \"stretch\" does nothing here. It works on ui.row, ui.column and ui.box."
            ),
            ("ui.box{ thickness = 2 }", "ui.box: \"thickness\" does nothing here. It works on ui.shape."),
            (
                "ui.glass{ center = false, ui.shape{ w = 4, h = 4 } }",
                "ui.glass: \"center\" does nothing here. It works on ui.row, ui.column and ui.box."
            ),
            (
                "ui.symbol{ name = \"clock\", pad = 4 }",
                "ui.symbol: \"pad\" does nothing here. It works on ui.row, ui.column, ui.stack, ui.box and ui.glass."
            )
        ] {
            XCTAssertEqual(try problems(element), [problem])
        }
        for element in [
            "ui.symbol{ name = \"bell\", pad = 4, ui.text{ text = \"3\" } }",
            "ui.icon{ app = \"no.such.app\", placeholder = \"clock\", size = 24 }",
            "ui.row{ marquee = true, scroll = true, maxWidth = 40, ui.text{ text = \"Hi\" } }"
        ] {
            XCTAssertEqual(try problems(element), [])
        }
    }

    func testWrapIsReportedWhereItDoesNothing() throws {
        for (element, name) in [
            ("ui.row{ wrap = true }", "ui.row"),
            ("ui.text{ key = \"title\", text = \"Hi\", wrap = true, reserve = \"Hello\" }", "ui.text \"title\""),
            ("ui.text{ text = \"Hi\", wrap = true, rotate = 90 }", "ui.text")
        ] {
            XCTAssertEqual(try problems(element), [
                "\(name): \"wrap\" does nothing here. It works on ui.input, "
                    + "and on ui.text without reserve or a quarter turn."
            ])
        }
        for element in [
            "ui.text{ text = \"Hi\", wrap = true }", "ui.text{ text = \"Hi\", wrap = true, rotate = 45 }",
            "ui.text{ text = \"Hi\", wrap = false, reserve = \"Hello\" }",
            "ui.input{ key = \"field\", wrap = true, rotate = 90 }"
        ] {
            XCTAssertEqual(try problems(element), [])
        }
    }

    func testAWrongValueIsReportedAndDrawnAsBefore() throws {
        for (element, plain, problem) in [
            (
                "ui.column{ align = \"left\" }", "ui.column{}",
                "ui.column: \"align\" can't be \"left\". Use \"center\", \"leading\", \"trailing\", \"top\", "
                    + "\"bottom\", \"topLeading\", \"topTrailing\", \"bottomLeading\" or \"bottomTrailing\"."
            ),
            (
                "ui.box{ animate = \"normal\" }", "ui.box{}",
                "ui.box: \"animate\" can't be \"normal\". Use a motion, a curve or a number of seconds."
            ),
            (
                "ui.box{ animate = \"sprng\" }", "ui.box{}",
                "ui.box: \"animate\" can't be \"sprng\". Did you mean \"spring\"?"
            ),
            (
                "ui.box{ animate = { curve = \"spacial\" } }", "ui.box{ animate = {} }",
                "ui.box: \"animate.curve\" can't be \"spacial\". Did you mean \"spatial\"?"
            ),
            (
                "ui.box{ appear = { opacity = 0, animate = \"normal\" } }",
                "ui.box{ appear = { opacity = 0, animate = \"none\" } }",
                "ui.box: \"appear.animate\" can't be \"normal\". Use a motion, a curve or a number of seconds."
            ),
            (
                "ui.box{ enter = { opacity = \"0\" } }", "ui.box{ enter = {} }",
                "ui.box: \"enter.opacity\" can't be \"0\". Use a number."
            ),
            (
                "ui.box{ loop = { rotate = 360 } }", "ui.box{ loop = {} }",
                "ui.box: \"loop.rotate\" can't be 360. Use { from, to, seconds }."
            ),
            (
                "ui.box{ w = \"100%\", h = 4 }", "ui.box{ w = 0, h = 4 }",
                "ui.box: \"w\" can't be \"100%\". Use a number."
            ),
            ("ui.box{ radius = 0 / 0 }", "ui.box{}", "ui.box: \"radius\" can't be nan. Use a number."),
            ("ui.box{ fill = true }", "ui.box{}", "ui.box: \"fill\" can't be true. Use a color."),
            (
                "ui.column{ scroll = \"false\" }", "ui.column{ scroll = true }",
                "ui.column: \"scroll\" can't be \"false\". Use true or false."
            ),
            (
                "ui.row{ stretch = \"cross\" }", "ui.row{ stretch = true }",
                "ui.row: \"stretch\" can't be \"cross\". Use true or false."
            ),
            ("ui.text{ text = {} }", "ui.text{}", "ui.text: \"text\" has a wrong value. Use text."),
            (
                "ui.box{ onClick = {} }", "ui.box{}",
                "ui.box: \"onClick\" has a wrong value. Use a function or a command."
            )
        ] {
            let script = try render(element)
            XCTAssertEqual(ShellVM.problems(in: script.vm), [problem])
            XCTAssertEqual(script.output, try render(plain).output, element)
        }
        XCTAssertEqual(try problems("""
        ui.box{ w = "12", animate = false, fill = false, material = false, help = false, onClick = false,
            enter = { curve = false }, false, nil, ui.text{ text = "", lines = math.huge, maxWidth = 20 } }
        """), [])
    }

    func testAnOffsetInARowOrColumnIsReported() throws {
        for offset in ["align = \"left\"", "align = \"center\"", "dx = 4", "dy = 0"] {
            let name = try XCTUnwrap(offset.split(separator: " ").first)
            let problem = "ui.text \"label\": \"\(name)\" does nothing in a row or column. It works in ui.stack."
            for parent in ["row", "column", "box"] {
                XCTAssertEqual(
                    try problems("ui.\(parent){ ui.text{ key = \"label\", text = \"Hi\", \(offset) } }"), [problem]
                )
            }
        }
        for element in [
            "ui.stack{ ui.text{ text = \"Hi\", align = \"top\", dx = 4 } }",
            "ui.text{ text = \"Hi\", dy = 4 }"
        ] {
            XCTAssertEqual(try problems(element), [])
        }
    }

    func testAChildThatIsNotAnElementIsReported() throws {
        for (element, problem) in [
            ("ui.row{ ui.box{}, \"Hi\" }", "ui.row: child 2 is \"Hi\", not an element."),
            ("ui.text{ \"Hi\" }", "ui.text: child 1 is \"Hi\", not an element. Did you mean text = \"Hi\"?"),
            ("ui.column{ function() end }", "ui.column: child 1 is not an element.")
        ] {
            XCTAssertEqual(try problems(element), [problem])
        }
    }

    func testCallingPopoutInsideAHandlerIsReportedOnce() throws {
        let script = try Script("""
        function render(ctx)
            return ui.row{ onClick = ui.popout, ui.box{ w = 1, h = 1, onClick = function() ui.popout() end } }
        end
        """)
        XCTAssertEqual(script.render().status, OMNI_OK, script.message)
        XCTAssertEqual(ShellVM.problems(in: script.vm), [])
        let action = try XCTUnwrap(ShellScriptHostTests().decode(script.output).last).content.action
        XCTAssertEqual(script.invoke(action), OMNI_OK, script.message)
        XCTAssertEqual(script.invoke(action), OMNI_OK, script.message)
        XCTAssertEqual(ShellVM.problems(in: script.vm), [
            "ui.popout() does nothing when a script calls it. Write onClick = ui.popout, "
                + "or call omniwm.run(\"shell toggle <widget>\")."
        ])
    }

    func testAMistakeIsReportedOnceForEveryDisplayAndDrawing() throws {
        let source = "function render(ctx) return ui.box{ colour = \"accent\" } end"
        let script = try Script(source)
        let second = try XCTUnwrap(omni_instance_create(script.vm))
        defer { omni_instance_destroy(second) }
        for instance in [script.instance, second, script.instance] {
            var stats = omni_render_stats()
            XCTAssertEqual(
                omni_instance_render(
                    instance,
                    OMNI_VIEW_BAR,
                    ShellWidgetPackage.renderBudget,
                    &stats,
                    &script.error,
                    script.error.count
                ),
                OMNI_OK, script.message
            )
        }
        let reported = ShellVM.problems(in: script.vm)
        XCTAssertEqual(reported.count, 1)

        let reloaded = try Script(source)
        XCTAssertEqual(ShellVM.problems(in: reloaded.vm), [])
        XCTAssertEqual(reloaded.render().status, OMNI_OK, reloaded.message)
        XCTAssertEqual(ShellVM.problems(in: reloaded.vm), reported)
    }

    func testDifferentMistakesOnElementsWithoutAKeyAreAllReported() throws {
        let mistakes = [
            "align = \"left\"", "align = \"right\"", "radius = {}", "colour = \"accent\"", "padding = 4",
            "enter = { opacity = \"none\" }", "enter = { scale = \"none\" }",
            "padding = 4, colour = 1"
        ]
        let children = (mistakes + mistakes).map { "ui.box{ \($0) }" }.joined(separator: ", ")
        let script = try render("ui.stack{ \(children) }")
        let reported = ShellVM.problems(in: script.vm)
        XCTAssertEqual(reported.count, mistakes.count - 1)
        XCTAssertEqual(Set(reported).count, reported.count)
        XCTAssertEqual(script.render().status, OMNI_OK, script.message)
        XCTAssertEqual(ShellVM.problems(in: script.vm), reported)
    }

    func testLongWrongValuesThatReadTheSameAreReportedOnce() throws {
        let longest = String(repeating: "a", count: Int(OMNI_PROBLEM_QUOTE_LIMIT))
        let values = [longest, longest + "b", longest + "c", longest.dropLast() + "é", longest.dropLast() + "è"]
        let children = values.map { "ui.box{ scroll = \"\($0)\" }" }.joined(separator: ", ")
        let keyed = ["first", "second"].map { "ui.box{ key = \"\(longest)\($0)\", scroll = 1 }" }
        let script = try render("ui.stack{ \(children), \(keyed.joined(separator: ", ")) }")
        XCTAssertEqual(ShellVM.problems(in: script.vm), [longest, longest + "…", longest.dropLast() + "…"].map {
            "ui.box: \"scroll\" can't be \"\($0)\". Use true or false."
        } + ["ui.box \"\(longest)…\": \"scroll\" can't be 1. Use true or false."])
    }

    func testALoopCannotFloodTheList() throws {
        let limit = Int(OMNI_PROBLEM_LIMIT)
        let script = try render("""
        (function()
            local rows = {}
            for index = 1, \(limit * 2) do
                rows[index] = ui.text{ key = "row " .. index, text = "Hi", colour = "accent" }
            end
            return ui.column(rows)
        end)()
        """)
        let reported = ShellVM.problems(in: script.vm)
        XCTAssertEqual(Set(reported).count, limit)
        XCTAssertEqual(reported.count, limit)
        XCTAssertEqual(script.render().status, OMNI_OK, script.message)
        XCTAssertEqual(ShellVM.problems(in: script.vm), reported)
    }

    func testNamesOmniWMUsesItselfAreNotMistakes() throws {
        XCTAssertEqual(try problems("""
        ui.stack{ id = "a", view = "b",
            ui.component{ id = "missing", view = "compact", props = { size = 1 }, w = 10, h = 10 } }
        """), [])
        XCTAssertEqual(
            try problems("ui.component{ id = \"clock\", view = \"compact\", colour = \"accent\" }"),
            ["ui.component \"clock\": \"colour\" is not a property."]
        )
    }

    @MainActor
    func testTheTableOfPropertiesMatchesTheTypes() throws {
        let types = try String(contentsOf: XCTUnwrap(ShellWidgetHost.definitionsURL), encoding: .utf8)
        var table: [String: Set<String>] = [:]
        var element = 0
        while let name = omni_element_type(element) {
            var names: Set<String> = []
            while let property = omni_element_property(element, names.count) {
                names.insert(String(cString: property))
            }
            table[String(cString: name)] = names.subtracting(hostNames)
            element += 1
        }
        var declared: [String: Set<String>] = [:]
        for constructor in types.matches(of: /(?m)^    (\w+): \(props: (\w+)\) -> Element,$/) {
            declared["ui.\(constructor.1)"] = try properties(of: String(constructor.2), in: types)
        }
        let component = try XCTUnwrap(declared.removeValue(forKey: "ui.component"))
        XCTAssertEqual(component.subtracting(hostNames), table["ui.stack"])
        XCTAssertTrue(component.isSuperset(of: ["id", "view", "props"]))
        XCTAssertEqual(Set(declared.keys), Set(table.keys))
        for (name, properties) in declared {
            XCTAssertEqual(properties.subtracting(table[name] ?? []), [], "\(name): only in the types")
            XCTAssertEqual((table[name] ?? []).subtracting(properties), [], "\(name): only in the table")
        }
    }

    private func properties(of type: String, in types: String) throws -> Set<String> {
        let header = try XCTUnwrap(types.range(of: "export type \(type) = "), type)
        var body = types[header.upperBound...]
        var names: Set<String> = []
        if let base = body.prefixMatch(of: /(\w+) &\s/) {
            names = try properties(of: String(base.1), in: types)
            body = body[base.range.upperBound...]
        }
        var depth = 0
        for line in body.split(separator: "\n") {
            if depth == 1,
               let property = line.prefixMatch(of: /\s+(?:read )?(\w+):/) { names.insert(String(property.1)) }
            depth += line.count { $0 == "{" } - line.count { $0 == "}" }
            if depth == 0 { return names }
        }
        throw MissingTestPrerequisite("\(type) has no closing brace")
    }
}
