// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import OmniWMScriptHost
import XCTest

final class ShellClickGrantVMTests: XCTestCase {
    func testBothInvokeExportsUseTheNativeClickBitAndRequireASurface() throws {
        let fixture = try ShellServiceVMFixture()
        fixture.load("""
        function render()
            return ui.box{w=10,h=10,onClick=function() assert(omniwm.open('https://example.test')) end}
        end
        """)
        for flex in [false, true] {
            for clicked in [true, false] {
                try fixture.invokeBar(clicked: clicked, flex: flex)
                let requests = fixture.drain()
                XCTAssertEqual(requests.map(\.kind), [OMNI_SERVICE_DESKTOP])
                XCTAssertEqual(requests.map(\.clicked), [clicked])
                XCTAssertTrue(fixture.complete(try XCTUnwrap(requests.first)))
            }
        }

        try fixture.invokeBar(clicked: true, hasSurface: false)
        let requests = fixture.drain()
        XCTAssertEqual(requests.map(\.kind), [OMNI_SERVICE_DESKTOP])
        XCTAssertEqual(requests.map(\.clicked), [false])
    }

    func testClickGrantFollowsSynchronousCoroutineExecutionAndEndsWithTheHandler() throws {
        let fixture = try ShellServiceVMFixture()
        fixture.load("""
        local function openLink()
            assert(omniwm.open('https://example.test'))
        end
        local inline = coroutine.create(openLink)
        local later
        function render()
            return ui.box{w=10,h=10,onClick=function()
                openLink()
                assert(coroutine.resume(inline))
                later = coroutine.create(openLink)
                local callback = coroutine.wrap(openLink)
                assert(omniwm.http({url='https://example.test'}, function() callback() end))
            end}
        end
        function trigger() assert(coroutine.resume(later)) end
        """)

        try fixture.invokeBar(clicked: true)
        let requests = fixture.drain()
        XCTAssertEqual(requests.map(\.kind), [OMNI_SERVICE_DESKTOP, OMNI_SERVICE_DESKTOP, OMNI_SERVICE_HTTP])
        XCTAssertEqual(requests.map(\.clicked), [true, true, false])
        XCTAssertTrue(fixture.complete(try XCTUnwrap(requests.first { $0.kind == OMNI_SERVICE_HTTP })))
        let callbackRequests = fixture.drain()
        XCTAssertEqual(callbackRequests.map(\.kind), [OMNI_SERVICE_DESKTOP])
        XCTAssertEqual(callbackRequests.map(\.clicked), [false])

        try fixture.trigger()
        let triggerRequests = fixture.drain()
        XCTAssertEqual(triggerRequests.map(\.kind), [OMNI_SERVICE_DESKTOP])
        XCTAssertEqual(triggerRequests.map(\.clicked), [false])
    }

    func testRootClickDoesNotGrantAnotherLiveComponentOwner() throws {
        let fixture = try ShellServiceVMFixture()
        fixture.component("""
        local component = {views = {}}
        function component.init()
            component.thread = coroutine.create(function()
                assert(omniwm.open('https://example.test/component'))
            end)
        end
        return component
        """)
        fixture.load("""
        local component = require('@component/child')
        function render()
            return ui.box{w=10,h=10,onClick=function()
                assert(coroutine.resume(component.thread))
                assert(omniwm.open('https://example.test/root'))
            end}
        end
        """)
        fixture.configure()

        try fixture.invokeBar(clicked: true)
        let requests = fixture.drain()
        XCTAssertEqual(requests.map(\.kind), [OMNI_SERVICE_DESKTOP, OMNI_SERVICE_DESKTOP])
        XCTAssertNotEqual(requests.first?.owner.owner, requests.last?.owner.owner)
        XCTAssertEqual(requests.map(\.clicked), [false, true])
    }

    func testRuntimeErrorClearsTheGrantBeforeTheNextTrigger() throws {
        let fixture = try ShellServiceVMFixture()
        fixture.load("""
        local function openLink()
            assert(omniwm.open('https://example.test'))
        end
        function render()
            return ui.box{w=10,h=10,onClick=function() openLink(); error('handler failed') end}
        end
        function trigger() openLink() end
        """)

        try fixture.invokeBar(clicked: true, expected: OMNI_ERR_RUNTIME)
        let clickRequests = fixture.drain()
        XCTAssertEqual(clickRequests.map(\.kind), [OMNI_SERVICE_DESKTOP])
        XCTAssertEqual(clickRequests.map(\.clicked), [true])

        try fixture.trigger()
        let triggerRequests = fixture.drain()
        XCTAssertEqual(triggerRequests.map(\.kind), [OMNI_SERVICE_DESKTOP])
        XCTAssertEqual(triggerRequests.map(\.clicked), [false])
    }
}
