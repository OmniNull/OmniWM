// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

extension IPCApplicationBridge {
    @MainActor
    static func shellResponse(for request: IPCShellRequest, id: String, controller: WMController) async -> IPCResponse {
        if case let .render(widget, path, popout) = request, request.isValid {
            return await shellRenderResponse(
                for: widget, popout: popout, file: URL(fileURLWithPath: path), id: id, controller: controller
            )
        }
        controller.noteUserAction()
        let result: ExternalCommandResult = switch request {
        case let .toggle(widget) where request.isValid:
            controller.commandHandler.performCommand(.shellToggle(widget))
        case let .trigger(widget, name, value) where request.isValid:
            controller.automationRefusal
                ?? controller.workspaceBarManager.applyShellRuntimeRequest(.trigger(
                    widget: widget,
                    name: name,
                    value: value
                ))
        case .profile,
             .theme,
             .eject,
             .initialize:
            await controller.workspaceBarManager.applyShellFileRequest(request)
        default:
            controller.workspaceBarManager.applyShellRequest(request)
        }
        return response(for: result, id: id, kind: .shell)
    }

    @MainActor
    private static func shellRenderResponse(
        for widget: String, popout: Bool, file: URL, id: String, controller: WMController
    ) async -> IPCResponse {
        let render: IPCShellRenderResult
        do {
            render = try await controller.renderShellWidget(widget, popout: popout, to: file)
        } catch {
            render = IPCShellRenderResult(error: error.localizedDescription)
        }
        let result = IPCResult(shellRender: render)
        guard render.error == nil else {
            return .failure(id: id, kind: .shell, code: .renderFailed, result: result)
        }
        return .success(id: id, kind: .shell, status: .executed, result: result)
    }
}
