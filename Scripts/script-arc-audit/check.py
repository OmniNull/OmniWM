# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import os
import re
import subprocess
import sys
import time
from functools import partial
from pathlib import Path


NO_OBSERVER_OWNERSHIP = {
    field: 0 for field in ("R", "L", "obj", "heap", "wS", "wU", "wO", "oR", "oL",
                           "oRV", "oAV", "cR", "cL", "uR", "uL", "bR", "bL", "VM")
}
ROUTES = {
    "setup/activation", "key/cold", "settings/key", "script/plain-key", "key/idle", "key/busy", "key/owned-busy", "key/workspace-8", "key/windows-200",
    "key/refusal-first", "key/refusal-repeat", "key/dispatch-window", "key/cmd-in-callback", "key/cmd-prebuilt", "key/cmd-build-argument", "move/by-name", "move/neighbor", "capture/no-placement", "capture/placement",
    "capture/placement-mutated", "capture/placement-excluded", "capture/placement-held-tab", "key/no-placement", "key/placement", "place/detach",
    "place/column", "title/no-observer", "native/title", "native/title+script", "native/minimize", "native/float",
    "native/fullscreen", "title/fresh", "title/replacement", "capture/fixed", "capture/workspace-8",
    "capture/windows-200", "title/owned-fresh", "title/owned-replacement",
}
STATE_AND_EDGE_KINDS = {
    "workspace.active", "window.active", "monitor.focused", "keybinds.submap", "config.reloaded",
    "window.open", "window.close", "window.move_to_workspace", "workspace.created", "workspace.removed",
    "workspace.move_to_monitor", "monitor.added", "monitor.removed", "monitor.layout_changed",
    "window.minimize", "window.fullscreen", "window.update_state",
}
FOCUS_KINDS = ("workspace.active", "window.active", "monitor.focused")
WINDOW_TRANSACTION_KINDS = ("window.open", "window.close", "window.move_to_workspace", "window.minimize", "window.update_state", "window.fullscreen")
CATALOG_TRANSACTIONS = ("catalog-bulk", "catalog-ranked", "catalog-unavailable")
DYNAMIC_EVENT_STRINGS = {
    "workspace.active": ("workspace name",),
    "window.active": ("bundle ID",),
    "monitor.focused": ("monitor name",),
    "window.open": ("bundle ID",),
    "window.minimize": ("bundle ID",),
    "workspace.move_to_monitor": ("workspace name", "previous monitor name", "new monitor name"),
}
RESIDENT_EVENT_MAIN_STORAGE = {"obj": 0, "heap": 0, "VM": 0}
PARKED_EVENT_WAKE = 1
DISCARDED_NATIVE_EVENT_NIL_RELEASE = 1
REENTRANT_WORKSPACE_REMOVAL_OBSERVER = 1
FOCUS_OBJC_OWNERS = ("registered receiver across a reentrant post",
                     "receiver at the Objective-C selector boundary", "notification at the selector boundary")
WINDOW_WEAK_LOOKUPS = {
    "window.move_to_workspace": ("controller while publishing the membership transaction",),
    "window.update_state": ("controller at mode recording", "controller at mode settlement"),
}
MULTIWORD_ROUTES = ("ancestry/extend", "ancestry/union", "ancestry/all-excluded", "ancestry/publication")
TITLE_TRANSACTIONS = ("title-ready", "title-pending")
WORKSPACE_KEYS = {f"{prefix}workspace-key/{action}-{outcome}" for prefix in ("", "warm/")
                  for action in ("next", "previous", "back")
                  for outcome in ("noop", "switch")}
TIMER_ROUTES = ("timer/empty", "timer/reads", "timer/effect")
DYNAMIC_TIMER_BASELINES = {"timer/dynamic-" + route.split("/", 1)[1]: route for route in TIMER_ROUTES}
DYNAMIC_TIMER_CONFIG_HEAPS = {"timer/dynamic-reads": 3}
TIMER_UNTOUCHED_KEY_CONFIG_COSTS = {
    "key/idle": (2, 4, 1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 7, 1),
    "key/cmd-prebuilt": (3, 5, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 4, 8, 1),
}
TIMER_EDIT_COSTS = {
    "timer/edit-control": (1, 2, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1),
    "timer/create": (16, 12, 3, 7, 0, 0, 0, 1, 1, 0, 0, 0, 0, 2, 1, 0, 2, 1),
    "timer/cancel": (1, 2, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1),
    "timer/refused": (1, 2, 1, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1),
    "timer/retire": (2, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 0, 0, 0),
}
TIMER_REFUSED_COLD_TLS = (1, 2, 1, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1)
TIMER_REARM_COSTS = {
    "timer/rearm": (7, 8, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1),
    "timer/replace-wait": (13, 15, 2, 4, 0, 0, 0, 1, 1, 0, 0, 0, 0, 3, 3, 0, 0, 0),
}
CAPTURE_LAUNCH_COSTS = {
    ("run-capture/submit", "producer"): (1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 0),
    ("run-capture/submit", "dequeue"): (1, 1, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 0, 0),
    ("run-capture/submit", "config"): (6, 9, 6, 11, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 5, 10, 1),
    ("run-capture/submit", "completion"): (17, 24, 4, 11, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 2, 7, 10, 0),
    ("run-capture/complete", "producer"): (15, 16, 1, 4, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 1, 0),
    ("run-capture/complete", "dequeue"): (5, 5, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 3, 3, 0),
    ("run-capture/complete", "config"): (2, 4, 1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 6, 1),
    ("run-capture/complete", "completion"): (7, 19, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 2, 0, 3, 0),
    ("run-capture/cap", "producer"): (15, 16, 1, 4, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 1, 0),
    ("run-capture/cap", "dequeue"): (5, 5, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 3, 3, 0),
    ("run-capture/cap", "config"): (2, 4, 1, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 6, 1),
    ("run-capture/cap", "completion"): (7, 19, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 2, 0, 3, 0),
    ("run-capture/refused", "producer"): (1, 3, 3, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0),
}
ROUTES.update(route for route, _ in CAPTURE_LAUNCH_COSTS)
CALLBACK_DISPATCH_ROUTES = ("key/dispatch-window", "key/cmd-in-callback", "key/cmd-prebuilt", "key/cmd-build-argument")
MARK_COST_FIELDS = ("R", "L", "obj", "heap", "bR", "bL")
MARK_COSTS = {
    "mark/set-changed": ((4, 6, 3, 5, 5, 10), (37, 43, 2, 2, 21, 24)),
    "mark/set-unchanged": ((4, 6, 3, 5, 5, 10), (35, 42, 1, 1, 19, 24)),
    "mark/summon-refused": ((4, 6, 3, 6, 5, 10), (121, 158, 21, 25, 56, 108)),
}
ROUTES.update(MARK_COSTS)
WORKSPACE_ACTION_COST_FIELDS = MARK_COST_FIELDS
WORKSPACE_ACTION_COSTS = {
    "workspace/focus-noop": ((3, 5, 2, 4, 5, 12), (11, 18, 0, 0, 7, 13)),
    "workspace/rename-unchanged": ((3, 5, 2, 4, 7, 18), (9, 16, 0, 0, 9, 16)),
    "workspace/rename-changed": ((3, 5, 2, 4, 7, 18), (28, 40, 1, 3, 37, 47)),
    "workspace/move-refused": ((3, 5, 2, 5, 5, 13), (126, 176, 22, 27, 83, 129)),
    "workspace/scroll-accepted": ((3, 5, 2, 4, 5, 13), (105, 115, 6, 8, 76, 67)),
    "workspace/scroll-clamped": ((3, 5, 2, 4, 5, 13), (105, 115, 6, 8, 76, 67)),
    "workspace/scroll-refused": ((3, 5, 2, 5, 5, 13), (146, 190, 19, 23, 75, 120)),
}
WORKSPACE_MOVE_ROUTE = "workspace/move-accepted"
WORKSPACE_NATIVE_ROUTES = {
    "workspace/focus-noop": "native/workspace-focus-noop",
    "workspace/rename-changed": "native/workspace-rename-changed",
    "workspace/scroll-accepted": "native/scroll-accepted",
    "workspace/scroll-clamped": "native/scroll-clamped",
}
NIRI_SCROLL_NATIVE_COSTS = {
    "native/scroll-accepted": (100, 105, 6, 8, 73, 58),
    "native/scroll-clamped": (100, 105, 6, 8, 73, 58),
    "native/scroll-refused": (63, 68, 1, 1, 39, 31),
    "reconcile/single": (220, 282, 12, 12, 117, 136),
    "reconcile/packed": (417, 498, 14, 14, 164, 173),
    "reconcile/excluded": (430, 517, 19, 19, 177, 192),
    "reconcile/centered": (425, 506, 14, 14, 168, 175),
}
ROUTES.update(WORKSPACE_ACTION_COSTS)
ROUTES.update(NIRI_SCROLL_NATIVE_COSTS)
GESTURE_PREVIEW_COSTS = {
    "native/overview-pinch-began": (25, 32, 0, 0, 38, 38),
    "native/overview-pinch-leaves-everything": (557, 930, 85, 574, 545, 967),
    "native/overview-pinch-changed": (313, 633, 64, 71, 568, 723),
    "native/overview-pinch-ended": (34, 42, 0, 0, 48, 48),
    "native/swipe-update": (28, 33, 1, 2, 20, 15),
    "native/swipe-tick": (30, 32, 0, 1, 21, 14),
}
ROUTES.update(GESTURE_PREVIEW_COSTS)
ROUTES.update((WORKSPACE_MOVE_ROUTE, "native/workspace-move-accepted", *WORKSPACE_NATIVE_ROUTES.values()))
RULE_APPLY_COSTS = {
    "focused": ((4, 7, 2, 4, 4, 8), (406, 498, 32, 32, 588, 629), (380, 464, 32, 32, 574, 611)),
    "by-id": ((4, 7, 2, 4, 4, 9), (396, 488, 32, 32, 580, 621), (380, 464, 32, 32, 574, 611)),
    "pid": ((4, 7, 2, 4, 4, 9), (703, 851, 56, 56, 1076, 1150), (684, 824, 56, 56, 1070, 1140)),
    "refused": ((4, 7, 2, 5, 4, 9), (82, 118, 17, 25, 35, 85), (0, 0, 0, 0, 0, 0)),
}
RULE_APPLY_CONTROL = "rule/apply-absent"
ROUTES.add(RULE_APPLY_CONTROL)
ROUTES.update(f"rule/apply-{target}" for target in RULE_APPLY_COSTS)
ROUTES.update(f"native/rule-apply-{target}" for target in RULE_APPLY_COSTS)
SHELL_CONTROL = "shell/absent"
SHELL_CONTROL_BASELINE = (
    (3, 1, 0, 0, 2, 2), (3, 1, 0, 0, 2, 0), (4, 8, 1, 3, 2, 7), (1, 6, 0, 0, 0, 2),
)
SHELL_CONTROL_COSTS = {
    "set-changed": ((5, 9, 2, 4, 6, 11), (34, 45, 2, 2, 39, 41), (29, 33, 2, 2, 37, 33)),
    "set-equal": ((5, 9, 2, 4, 6, 11), (5, 12, 0, 0, 2, 8), (0, 0, 0, 0, 0, 0)),
    "unset-missing": ((5, 9, 2, 4, 5, 10), (5, 12, 0, 0, 2, 7), (0, 0, 0, 0, 0, 0)),
    "toggle-popup": ((5, 9, 2, 4, 5, 10), None, None),
    "trigger-accepted": ((6, 10, 2, 4, 7, 41), (11, 19, 1, 1, 6, 11), (5, 5, 1, 1, 4, 2)),
    "trigger-refused": ((6, 10, 2, 5, 7, 41), (85, 125, 17, 21, 35, 88), (1, 1, 0, 0, 0, 0)),
}
ROUTES.add(SHELL_CONTROL)
ROUTES.update(f"shell/{action}" for action in SHELL_CONTROL_COSTS)
ROUTES.update(f"native/shell-{action}" for action in SHELL_CONTROL_COSTS)
WIDGET_PALETTE_CONTROL = "palette/flex-control"
WIDGET_SHELL_ROUTES = (
    "widget/plain-render", "widget/plain-click", "widget/plain-gesture",
    "widget/worker-flex-click", "widget/worker-flex-full", "widget/worker-flex-retired",
    "widget/worker-flex-failed-handler",
)
WIDGET_FLEX_REFUSALS = ("widget/flex-full", "widget/flex-retired", "widget/flex-failed-handler")
WIDGET_EXACT_COSTS = {
    ("widget/ingress-click", "producer"): (19, 19, 1, 1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 12, 0),
    ("widget/ingress-gesture", "producer"): (22, 21, 2, 2, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 12, 0),
    ("widget/plain-render", "config"): (97, 104, 3, 8, 0, 0, 0, 2, 3, 1, 0, 0, 0, 3, 2, 135, 147, 0),
    ("widget/plain-delivery", "producer"): (45, 71, 7, 7, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 41, 56, 0),
    ("widget/plain-click", "config"): (40, 63, 9, 15, 0, 0, 0, 2, 3, 1, 0, 0, 0, 3, 2, 47, 82, 0),
    ("widget/plain-gesture", "config"): (40, 68, 9, 15, 0, 0, 0, 2, 3, 1, 0, 0, 0, 3, 2, 47, 87, 0),
    ("widget/worker-flex-click", "config"): (51, 77, 11, 20, 0, 0, 0, 2, 3, 1, 0, 0, 0, 3, 2, 57, 95, 0),
    ("widget/flex-click", "producer"): (6, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 0),
    ("widget/flex-full", "producer"): (3, 4, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    ("palette/flex-control", "producer"): (3, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 0),
}
ROUTES.update((WIDGET_PALETTE_CONTROL, "widget/flex-click", *WIDGET_SHELL_ROUTES, *WIDGET_FLEX_REFUSALS))
ROUTES.update(route for route, _ in WIDGET_EXACT_COSTS)
LAYOUT_CHANGES = ("layout/renumber", "layout/viewport", "layout/layout-only")
LAYOUT_DORMANT_COSTS = {
    "layout/dormant-full": (69, 95, 5, 7, 12, 1, 0, 2, 3, 1, 0, 0, 0, 0, 0, 32, 51, 0),
    "layout/interactive-dormant": (3, 4, 0, 2, 4, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0),
    "layout/interactive-tabbed-dormant": (103, 143, 9, 11, 12, 1, 0, 10, 11, 1, 0, 0, 0, 0, 0, 67, 91, 0),
    "layout/dormant-tick": (3, 4, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
}
ROUTES.update((
    *LAYOUT_DORMANT_COSTS,
    "layout/subscribed-tick", "layout/unchanged", "layout/interactive-subscribed", "layout/interactive-tabbed-subscribed",
    "layout/summary", "layout/summary-tabbed", "layout/enqueue", *LAYOUT_CHANGES,
))
SHORTCUT_YIELD_ROUTES = ("yield/focus-dormant", "yield/focus-enter", "yield/focus-unchanged", "yield/focus-leave")
ROUTES.update(SHORTCUT_YIELD_ROUTES)
APP_ACTIVATION_ROUTES = tuple(
    f"app/{boundary}-{status}" for boundary in ("ingress", "drain") for status in ("control", "dormant", "listened")
)
SYSTEM_EVENT_ROUTES = tuple(
    f"system/{kind}-{status}" for kind in ("sleep", "wake", "theme") for status in ("dormant", "listened")
) + ("system/theme-unchanged",)
EVENT_FILTER_PATHS = ("controller", "manager", "latest", "title")
EVENT_FILTER_VARIANTS = ("control", "hit", "miss", "partial")
ROUTES.update((*APP_ACTIVATION_ROUTES, *SYSTEM_EVENT_ROUTES))
ROUTES.update(f"filter/{path}-{variant}" for path in EVENT_FILTER_PATHS for variant in EVENT_FILTER_VARIANTS)
WINDOW_GEOMETRY_QUERIES = {
    "geometry/dormant": (1, 1, 0, 0),
    "geometry/dormant-floating": (0, 0, 0, 0),
    "geometry/dormant-tiled": (0, 0, 0, 1),
    "geometry/app-move": (1, 1, 0, 0),
    "geometry/own": (1, 1, 0, 0),
    "geometry/floating-drag": (1, 1, 0, 0),
    "geometry/tiled-drag": (0, 0, 0, 1),
}
ROUTES.update(WINDOW_GEOMETRY_QUERIES)
WINDOW_GEOMETRY_PRODUCER_COSTS = {
    "geometry/dormant": (37, 53, 5, 7, 6, 0, 0, 7, 7, 0, 0, 0, 0, 2, 3, 19, 17, 0),
    "geometry/dormant-floating": (6, 11, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 1, 0),
    "geometry/dormant-tiled": (34, 51, 3, 3, 11, 0, 0, 2, 2, 0, 0, 0, 0, 0, 0, 25, 19, 0),
    "geometry/app-move": (42, 58, 5, 7, 6, 0, 0, 8, 8, 0, 0, 0, 0, 3, 4, 22, 21, 0),
    "geometry/own": (41, 59, 3, 5, 7, 0, 0, 6, 6, 0, 0, 0, 0, 2, 3, 19, 16, 0),
    "geometry/floating-drag": (47, 70, 3, 5, 12, 0, 0, 3, 3, 0, 0, 0, 0, 3, 4, 29, 23, 0),
    "geometry/tiled-drag": (36, 53, 3, 3, 11, 0, 0, 3, 3, 0, 0, 0, 0, 1, 1, 28, 23, 0),
}
WINDOW_GEOMETRY_DELIVERY_ROUTES = ("geometry/app-move", "geometry/floating-drag", "geometry/tiled-drag")
WINDOW_GEOMETRY_DELIVERY_COSTS = {
    "dequeue": (3, 1, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 4, 0),
    "config": (5, 8, 1, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 4, 8, 1),
    "completion": (1, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 2, 0),
}
NATIVE_EVENT_EXACT_COSTS = {
    ("app/drain-control", "producer"): (4, 10, 0, 0, 4, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 0),
    ("app/drain-listened", "completion"): (1, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 2, 0),
    ("app/drain-listened", "config"): (2, 5, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 7, 1),
    ("app/drain-listened", "dequeue"): (3, 1, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 4, 0),
    ("app/drain-listened", "producer"): (6, 12, 0, 0, 4, 1, 0, 0, 0, 0, 0, 0, 0, 1, 2, 2, 6, 0),
    ("app/ingress-control", "producer"): (1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    ("app/ingress-listened", "producer"): (1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 2, 0),
    ("filter/controller-control", "completion"): (1, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 3, 0),
    ("filter/controller-control", "config"): (6, 11, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 4, 8, 1),
    ("filter/controller-control", "dequeue"): (5, 3, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 4, 4, 0),
    ("filter/controller-control", "producer"): (45, 45, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 39, 29, 0),
    ("filter/controller-miss", "producer"): (1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 0),
    ("filter/latest-control", "completion"): (1, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 3, 0),
    ("filter/latest-control", "config"): (6, 11, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 4, 8, 1),
    ("filter/latest-control", "dequeue"): (46, 45, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 39, 31, 0),
    ("filter/latest-control", "producer"): (2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 2, 0),
    ("filter/latest-miss", "producer"): (1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 3, 0),
    ("filter/manager-control", "completion"): (1, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 3, 0),
    ("filter/manager-control", "config"): (7, 15, 1, 7, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 6, 14, 1),
    ("filter/manager-control", "dequeue"): (5, 3, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 4, 4, 0),
    ("filter/manager-control", "producer"): (45, 46, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 40, 32, 0),
    ("filter/manager-miss", "producer"): (1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 6, 0),
    ("filter/title-control", "completion"): (1, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 3, 0),
    ("filter/title-control", "config"): (3, 8, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 6, 1),
    ("filter/title-control", "dequeue"): (46, 45, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 39, 31, 0),
    ("filter/title-control", "producer"): (2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 0),
    ("filter/title-miss", "producer"): (1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 0),
    ("system/sleep-listened", "completion"): (1, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 2, 0),
    ("system/sleep-listened", "config"): (4, 9, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 7, 1),
    ("system/sleep-listened", "dequeue"): (3, 3, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 3, 0),
    ("system/sleep-listened", "producer"): (3, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 0),
    ("system/theme-listened", "completion"): (1, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 2, 0),
    ("system/theme-listened", "config"): (4, 9, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 7, 1),
    ("system/theme-listened", "dequeue"): (3, 1, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 4, 0),
    ("system/theme-listened", "producer"): (1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 1, 0),
}
COMMAND_SELECTORS = ("cmd/integer", "cmd/string-index", "cmd/invalid-selector", "window/integer", "window/string-index")
ROUTES.update(COMMAND_SELECTORS)
CALLBACK_COMMAND_BUILDS = {
    ("key/cmd-in-callback", "key/cmd-prebuilt"): ({"R": 0, "L": 1, "obj": 0, "heap": 0},
        "Resolving an argument-free omniwm.cmd uses no new owner or storage."),
    ("key/cmd-build-argument", "key/idle"): ({"R": 0, "L": 2, "obj": 1, "heap": 1},
        "The neutral constructor consumes the existing argument array without retaining it."),
    ("cmd/integer", "cmd/string-index"): ({"R": 0, "L": 0, "obj": 0, "heap": 0, "bR": 0, "bL": -1},
        "An integer selector builds the same action with no extra Swift ownership or storage."),
    ("window/integer", "window/string-index"): ({"R": 0, "L": 0, "obj": 0, "heap": 0, "bR": 0, "bL": -1},
        "An integer workspace selector stages the same window action with no extra Swift ownership or storage."),
}
ROUTES.update({prefix + kind for kind in STATE_AND_EDGE_KINDS for prefix in ("absent/", "event/")})
ROUTES.update("native/" + kind + suffix for kind in FOCUS_KINDS for suffix in ("+script", "+listener"))
ROUTES.update("owned/" + kind for kind in DYNAMIC_EVENT_STRINGS)
ROUTES.update("native/" + kind + suffix for kind in CATALOG_TRANSACTIONS for suffix in ("", "+script"))
ROUTES.update("native/" + kind + suffix for kind in WINDOW_TRANSACTION_KINDS for suffix in ("", "+script"))
ROUTES.update(("native/focus", *TIMER_ROUTES, *MULTIWORD_ROUTES, *WORKSPACE_KEYS))
ROUTES.update((*DYNAMIC_TIMER_BASELINES, *TIMER_EDIT_COSTS, *TIMER_REARM_COSTS))
ROUTES.update("native/" + kind + suffix for kind in TITLE_TRANSACTIONS for suffix in ("", "+script"))
PHASES = ("producer", "dequeue", "config", "completion")
PUBLISHED_REFUSAL = ({"R": 0, "L": 0, "obj": 0, "heap": 0, "VM": 0},
                     "An identical published refusal transfers no ownership and needs no storage or VM entry.")
NATIVE_NO_OP = ({"obj": 0, "heap": 0, "VM": 0}, "A matched one-display monitor no-op needs no storage or VM.")
RESIDENT_KEY_STORAGE = ({"obj": 0, "heap": 0}, "Activation provides the worker and its in-flight slot.")
WAKE_TRANSFERS = {"key/idle": 1, "key/busy": 0}
MAIN_EXECUTOR_JOB_TRANSFER = 1
CALLBACK_OWNER_RELEASE = 1
CONTROLLER_RELEASE_AFTER_HOP = 1
PARK_EXECUTOR_RELEASE = 1
CAPTURED_DYNAMIC_BUNDLE_OWNER = 1
CAPTURED_DYNAMIC_WORKSPACE_OWNER = 1
CAPTURED_STRING_OWNERS = CAPTURED_DYNAMIC_BUNDLE_OWNER + CAPTURED_DYNAMIC_WORKSPACE_OWNER
NATIVE_PREVIOUS_HANDLER_GUARDS = 4
NATIVE_PREVIOUS_HISTORY_LOOKUPS = 2
NATIVE_DISPATCH_OWNERS = 2
NATIVE_PREVIOUS_WEAK_PROMOTIONS = 3
NATIVE_RETAIN_CEILING = NATIVE_PREVIOUS_HANDLER_GUARDS + NATIVE_PREVIOUS_HISTORY_LOOKUPS + NATIVE_DISPATCH_OWNERS
NATIVE_RELEASE_CEILING = NATIVE_RETAIN_CEILING + NATIVE_PREVIOUS_WEAK_PROMOTIONS
CAPTURED_DYNAMIC_TITLE_OWNER = 1
OWNED_TITLE_STRINGS = CAPTURED_DYNAMIC_BUNDLE_OWNER + CAPTURED_DYNAMIC_TITLE_OWNER
TITLE_OWNER_TRANSFERS = {
    "title/fresh": (0, 0),
    "title/replacement": (0, 0),
    "title/owned-fresh": (OWNED_TITLE_STRINGS, 0),
    "title/owned-replacement": (OWNED_TITLE_STRINGS, OWNED_TITLE_STRINGS),
}
TITLE_IDLE_WAKE = {"title/fresh", "title/owned-fresh"}
BORROWED_TITLE_REGISTRATION = ({"wS": 0, "wU": 0, "wO": 0, "VM": 0},
                               "Synchronous title publication borrows the native controller and registered queue.")
NATIVE_TITLE_PRODUCER_AT_DCDFF9956 = {
    "native/title": (239, 291, 24, 24),
    "native/title+script": (254, 307, 24, 26),
}
PLACEMENT_CAPTURES = (
    "capture/placement", "capture/placement-mutated", "capture/placement-excluded", "capture/placement-held-tab"
)
COLUMN_CAPTURES = ("capture/columns-held-tab", "capture/columns-excluded")
COLUMN_EDITS = (("capture/columns-after-edit", "engine/projection-rebuild"),
                ("capture/columns-after-edit-excluded", "engine/columns-rebuild"))
ROUTES.update((*COLUMN_CAPTURES, *(route for pair in COLUMN_EDITS for route in pair)))
FOCUS_TARGET_CAPTURES = ("capture/focus-target", "capture/focus-target-exit", "capture/focus-target-fallback")
FOCUS_TARGET_EVENTS = tuple(route.replace("capture/", "event/workspace.active+") for route in FOCUS_TARGET_CAPTURES)
ROUTES.update(("capture/no-focus-target", *FOCUS_TARGET_CAPTURES, *FOCUS_TARGET_EVENTS))
MIXED_READ_EVENTS = tuple(tuple("event/workspace.active+" + name for name in family) for family in (
    ("shared-frames", "shared-plain", "solo-frames", "solo-plain"),
    ("shared-columns", "shared-plain-columns", "solo-columns", "solo-plain-columns"),
    ("shared-details", "shared-plain-details", "solo-details", "solo-plain-details"),
    ("shared-list-details", "shared-plain-list-details", "solo-list-details", "solo-plain-list-details"),
    ("shared-dwindle", "shared-plain-dwindle", "solo-dwindle", "solo-plain-dwindle"),
))
ROUTES.update(("move/floating-frame", "capture/details-excluded", "capture/list-details", "capture/list-details-excluded",
               *(route for family in MIXED_READ_EVENTS for route in family)))
MARK_CAPTURES = tuple(f"capture/marks-{size}-cap" for size in ("under", "at", "over"))
ROUTES.update(("capture/no-marks", "capture/marks-ordering", *MARK_CAPTURES))
SAVED_READ_CAPTURES = ("capture/apps-grouped", "capture/apps-over-cap", "capture/rules-over-cap")
ROUTES.update(("capture/app-rule-control", "capture/no-apps-or-rules", "first/capture/apps-grouped", *SAVED_READ_CAPTURES))
BAR_READ_SIZES = (("capture/workspace-bar-64", "capture/workspace-bar-256"),
                  ("capture/workspace-bar-grouped-64", "capture/workspace-bar-grouped-256"))
BAR_READ_CAPTURES = tuple(route for pair in BAR_READ_SIZES for route in pair)
ROUTES.update(("capture/workspace-bar-control", "capture/no-workspace-bar", "first/capture/workspace-bar", *BAR_READ_CAPTURES))
SHELL_CAPTURES = ("capture/shell-under-cap", "capture/shell-over-cap")
ROUTES.update(("capture/shell-control", "capture/no-shell", *SHELL_CAPTURES))
ROUTES.update(("gather/join", "gather/unchanged", "gather/refused"))
PLACEMENT_ADMISSION_ROUTES = ("absent", "unmatched", "below", "tab", "redirect", "native-tab")
PLACEMENT_ADMISSION_PHASES = ("event", "admit", "plan", "submit")
PLACEMENT_ADMISSION_COSTS = {
    ('absent', 'event'): (30, 46, 11, 14, 6, 0, 0, 3, 5, 4, 0, 0, 0, 1, 1, 18, 15, 0),
    ('absent', 'admit'): (262, 356, 49, 58, 14, 0, 0, 35, 40, 9, 0, 0, 0, 3, 4, 356, 369, 0),
    ('absent', 'plan'): (574, 728, 53, 54, 41, 0, 0, 4, 8, 0, 0, 0, 0, 1, 0, 233, 267, 0),
    ('absent', 'submit'): (480, 567, 58, 66, 6, 0, 4, 29, 36, 1, 0, 0, 0, 0, 0, 505, 526, 0),
    ('below', 'event'): (30, 46, 11, 14, 6, 0, 0, 3, 5, 4, 0, 0, 0, 1, 1, 18, 15, 0),
    ('below', 'admit'): (267, 362, 50, 59, 14, 0, 0, 35, 40, 9, 0, 0, 0, 3, 4, 358, 371, 0),
    ('below', 'plan'): (589, 746, 56, 57, 42, 0, 0, 5, 9, 0, 0, 0, 0, 1, 0, 241, 277, 0),
    ('below', 'submit'): (480, 567, 58, 66, 6, 0, 4, 29, 36, 1, 0, 0, 0, 0, 0, 505, 526, 0),
    ('tab', 'event'): (30, 46, 11, 14, 6, 0, 0, 3, 5, 4, 0, 0, 0, 1, 1, 18, 15, 0),
    ('tab', 'admit'): (267, 362, 50, 59, 14, 0, 0, 35, 40, 9, 0, 0, 0, 3, 4, 358, 371, 0),
    ('tab', 'plan'): (471, 603, 41, 41, 36, 0, 0, 5, 10, 0, 0, 0, 0, 1, 0, 215, 243, 0),
    ('tab', 'submit'): (762, 959, 99, 105, 11, 0, 1, 49, 52, 1, 0, 0, 0, 0, 0, 820, 889, 0),
    ('redirect', 'event'): (30, 46, 11, 14, 6, 0, 0, 3, 5, 4, 0, 0, 0, 1, 1, 18, 15, 0),
    ('redirect', 'admit'): (269, 363, 50, 59, 14, 0, 0, 35, 40, 9, 0, 0, 0, 3, 4, 364, 379, 0),
    ('redirect', 'plan'): (541, 695, 53, 54, 41, 0, 0, 4, 8, 0, 0, 0, 0, 1, 0, 233, 267, 0),
    ('redirect', 'submit'): (479, 562, 55, 61, 6, 0, 4, 26, 35, 1, 0, 0, 0, 0, 0, 506, 526, 0),
    ('native-tab', 'event'): (30, 46, 11, 14, 6, 0, 0, 3, 5, 4, 0, 0, 0, 1, 1, 18, 15, 0),
    ('native-tab', 'admit'): (262, 356, 49, 58, 14, 0, 0, 35, 40, 9, 0, 0, 0, 3, 4, 356, 369, 0),
    ('native-tab', 'plan'): (549, 824, 75, 77, 64, 0, 0, 4, 14, 0, 0, 0, 0, 5, 0, 238, 351, 0),
    ('native-tab', 'submit'): (555, 719, 79, 85, 11, 0, 1, 46, 49, 1, 0, 0, 0, 0, 0, 573, 634, 0),
}
PLACEMENT_ADMISSION_WORK = {
    ('platform', 'absent'): (1, 1, 1, 1, 1, 2, 0),
    ('platform', 'below'): (1, 1, 1, 1, 1, 2, 0),
    ('platform', 'tab'): (1, 1, 1, 1, 1, 1, 1),
    ('platform', 'redirect'): (1, 1, 1, 1, 1, 1, 0),
    ('platform', 'native-tab'): (1, 1, 1, 1, 1, 1, 1),
    ('work', 'absent'): (1, 1, 1, 3, 1),
    ('work', 'below'): (1, 1, 1, 3, 1),
    ('work', 'tab'): (1, 1, 1, 3, 1),
    ('work', 'redirect'): (1, 1, 1, 3, 1),
    ('work', 'native-tab'): (1, 1, 1, 3, 1),
    ('topology', 'absent'): (1, 3, 3, 2, 2),
    ('topology', 'below'): (1, 3, 3, 2, 2),
    ('topology', 'tab'): (1, 3, 3, 2, 2),
    ('topology', 'redirect'): (1, 3, 3, 0, 0),
    ('topology', 'native-tab'): (1, 3, 3, 2, 2),
}
ROUTES.update(
    f"placement-admission/{route}/{phase}"
    for route in PLACEMENT_ADMISSION_ROUTES for phase in PLACEMENT_ADMISSION_PHASES
)
BATCH_ROUTES = ("batch/absent", "batch/single", "batch/multi", "batch/refused")
BATCH_STAGE_NAMES = ("eligibility", "projection", "staleness", "application")
BATCH_CALLBACK_COSTS = {
    'batch/single': (
        (4, 11, 6, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 5, 12, 1),
        (287, 370, 31, 40, 8, 0, 0, 7, 9, 0, 0, 0, 0, 1, 1, 251, 283, 0),
    ),
    'batch/multi': (
        (4, 17, 12, 14, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 5, 15, 1),
        (540, 738, 57, 74, 37, 0, 0, 13, 19, 0, 0, 0, 0, 3, 1, 462, 557, 0),
    ),
    'batch/refused': (
        (4, 17, 12, 14, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 5, 15, 1),
        (152, 197, 21, 21, 4, 0, 0, 4, 4, 0, 0, 0, 0, 3, 5, 93, 135, 0),
    ),
}
BATCH_TRANSACTION_COSTS = {
    ('batch/single', 'eligibility'): (42, 46, 8, 9, 2, 0, 0, 2, 2, 0, 0, 0, 0, 0, 0, 29, 22, 0),
    ('batch/single', 'projection'): (23, 37, 7, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16, 25, 0),
    ('batch/single', 'staleness'): (1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0),
    ('batch/single', 'application'): (219, 276, 16, 16, 6, 0, 0, 5, 7, 0, 0, 0, 0, 0, 0, 204, 227, 0),
    ('batch/multi', 'eligibility'): (91, 99, 9, 10, 4, 0, 0, 4, 4, 0, 0, 0, 0, 0, 0, 74, 59, 0),
    ('batch/multi', 'projection'): (83, 111, 15, 27, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 63, 83, 0),
    ('batch/multi', 'staleness'): (1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0),
    ('batch/multi', 'application'): (363, 517, 33, 35, 33, 0, 0, 9, 15, 0, 0, 0, 0, 2, 0, 323, 406, 0),
    ('batch/refused', 'eligibility'): (82, 93, 4, 4, 4, 0, 0, 4, 4, 0, 0, 0, 0, 0, 0, 69, 58, 0),
}
BATCH_SHARED_KEY_COSTS = (
    (1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 0),
    (1, 1, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 0, 0),
)
BATCH_PARENT_USER_CODE_COSTS = {
    "key/idle": (
        (2, 4, 1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 7, 1),
        (1, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 2, 0),
    ),
    "key/dispatch-window": (
        (3, 5, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 6, 16, 1),
        (8, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 3, 9, 0),
    ),
    "key/cmd-in-callback": (
        (3, 6, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 4, 10, 1),
        (6, 13, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 5, 10, 0),
    ),
    "key/cmd-prebuilt": (
        (3, 5, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 4, 8, 1),
        (6, 13, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 5, 10, 0),
    ),
    "key/cmd-build-argument": (
        (2, 6, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 11, 1),
        (1, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 2, 0),
    ),
}
ROUTES.update(BATCH_ROUTES)
ROUTES.update(("replace/applied", "replace/stale", "replace/malformed"))
NAMED_KEY_PAIRS = (("named/hit", "window/hit"), ("named/ref-hit", "window/ref-hit"),
                   ("named/tap-press", "window/tap-press"), ("named/tap-release", "window/tap-release"))
ROUTES.update((*(route for pair in NAMED_KEY_PAIRS for route in pair), "named/miss", "named/luau", "named/luau-control"))
HELD_KEY_COSTS = {
    "held/window-press": (7, 8, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 6, 7, 0),
    "held/window-repeat": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "held/settings-sided-press": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "held/settings-sided-repeat": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "held/named-press": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "held/named-repeat": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "held/sided-press": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "held/sided-repeat": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "held/unbound-repeat": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
}
ROUTES.update(HELD_KEY_COSTS)
RELEASE_KEY_COSTS = {
    "held/window-release": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "held/settings-sided-release": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "held/named-release": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "held/sided-release": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/named-press": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/named-repeat": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/named-release": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "release/sided-press": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/sided-repeat": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/sided-release": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "release/retired-release": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/carbon-native-press": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "release/carbon-native-repeat": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "release/carbon-native-release": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/carbon-mixed-press": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "release/carbon-mixed-repeat": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "release/carbon-mixed-release": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/carbon-press": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/carbon-repeat": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "release/carbon-release": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
}
ROUTES.update(RELEASE_KEY_COSTS)
ONE_SHOT_KEY_COSTS = {
    "oneshot/escape": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 2, 0),
    "oneshot/ordinary-press": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "oneshot/miss": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "oneshot/press": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 6, 0),
    "oneshot/held-press": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 6, 0),
    "oneshot/held-repeat": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 0),
    "oneshot/release-press": (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    "oneshot/release": (4, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 6, 0),
}
ROUTES.update(ONE_SHOT_KEY_COSTS)
MODE_CHORD_COSTS = {
    "named/chord-hit": ONE_SHOT_KEY_COSTS["oneshot/ordinary-press"],
    "named/chord-miss": ONE_SHOT_KEY_COSTS["oneshot/miss"],
}
ROUTES.update(MODE_CHORD_COSTS)
STORE_ROUTES = ("store/get", "store/get-list", "store/equal-set", "store/changed-set", "store/batch-8",
                "store/large-write", "store/cold-get", "store/get-nested", "store/equal-nested-set")
STORE_NESTED_CONFIG_COSTS = {
    "store/get-nested": (17, 19, 1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 19, 19, 1),
    "store/equal-nested-set": (22, 43, 11, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 37, 58, 1),
}
STORE_WRITES = {"store/changed-set": 1, "store/batch-8": 1, "store/large-write": 1}
ROUTES.update(("store/control", *STORE_ROUTES))
SHARED_LISTENER_FIELDS = ("R", "L", "obj", "VM")
SCRIPT_WORKER_MALLOCS = ("Mallocs on the script worker are left out: Luau's page and string-table growth follows the "
                         "incremental collector's phase, not the listeners' reads.")
DWINDLE_TREE_HOLDS = {
    "splits": ({"R": 2, "L": 2}, "Each split retains both children while the walk recurses into them."),
    "leaves": ({"R": 2, "L": 2, "bR": 1, "bL": 1},
               "Each leaf retains its tile through the copy of its node kind and holds its member array across "
               "the caller's leaf callback."),
}
EXACT_COSTS = {
    **{(route, phase): RESIDENT_KEY_STORAGE for route in (*WAKE_TRANSFERS, "key/owned-busy")
       for phase in ("producer", "dequeue", "completion")},
    **{(route, "producer"): BORROWED_TITLE_REGISTRATION for route in TITLE_OWNER_TRANSFERS},
    **{(route, "producer"): ({"obj": 0, "heap": 0, "VM": 0},
       "Back and Forth with no previous workspace needs no transition, result snapshot or cache rebuild.")
       for route in WORKSPACE_KEYS if route.endswith("/back-noop")},
    ("key/refusal-repeat", "producer"): PUBLISHED_REFUSAL,
    ("settings/key", "producer"): NATIVE_NO_OP,
    ("script/plain-key", "producer"): NATIVE_NO_OP,
    ("title/no-observer", "producer"): (NO_OBSERVER_OWNERSHIP, "An absent observer transfers no ownership."),
}


def check_window_rows(table, output):
    shapes = {match[1]: {"splits": int(match[2]), "leaves": int(match[3])}
              for match in re.finditer(r"^dwindle-shape (\S+) splits=(\d+) leaves=(\d+)$", output, re.M)}
    sizes = sorted({int(match[1]) for route, phase in table if phase == "producer"
                    and (match := re.fullmatch(r"rows/niri/(?:workspace|windows|framed)-(\d+)", route))})
    if len(sizes) < 3:
        sys.exit(f"The window-row control needs the workspace size, the full size and the row limit, got {sizes}")
    first = sizes[0]
    routes = ("first/rows/niri/workspace", "first/rows/niri/windows", "first/rows/niri/framed",
              "first/rows/niri/columned", "rows/niri/workspace", "rows/niri/windows", "rows/niri/framed",
              "rows/niri/columned", "rows/dwindle/workspace", "rows/dwindle/windows", "rows/dwindle/framed",
              "rows/dwindle/columned", "first/rows/dwindle/tree", "rows/dwindle/tree", "rows/dwindle/group",
              "rows/niri/tree")
    for kind in routes:
        baseline = table.get((f"{kind}-{first}", "producer"))
        for size in sizes[1:]:
            larger = table.get((f"{kind}-{size}", "producer"))
            if not baseline or not larger:
                sys.exit(f"Missing matched {kind} capture for {first} and {size} rows")
            for field in NO_OBSERVER_OWNERSHIP:
                extra = int(larger[field]) - int(baseline[field])
                allowed, reason = 0, ""
                if kind.endswith("rows/dwindle/tree"):
                    tree = kind.removeprefix("first/")
                    for unit, (holds, why) in DWINDLE_TREE_HOLDS.items():
                        if field in holds:
                            added = shapes[f"{tree}-{size}"][unit] - shapes[f"{tree}-{first}"][unit]
                            allowed += holds[field] * added
                            reason += " " + why
                if extra != allowed:
                    sys.exit(f"{kind}: {size - first} additional rows must add {allowed} {field}, got {extra}.{reason}")
    for kind in ("rows/niri/framed", "rows/dwindle/framed", "rows/niri/columned", "rows/dwindle/columned",
                 "rows/dwindle/tree", "rows/dwindle/group", "rows/niri/tree"):
        for size in sizes:
            counts = table[f"{kind}-{size}", "producer"]
            if int(counts["obj"]) or int(counts["heap"]):
                sys.exit(f"{kind}-{size}: a warm capture with a read modifier allocates nothing: {counts}")
    larger = " and ".join(str(size) for size in sizes[1:])
    print(f"capture/row-delta {first} to {larger} windows: zero additional ARC, allocations, weak promotions or VM entries, "
          "apart from the per-split and per-leaf Dwindle tree holds")


def check_transaction_owners(table, kind, pairs=(), released=(), native_only_releases=()):
    baseline = "native/" + kind + ("+listener" if kind in FOCUS_KINDS else "")
    native = table[baseline, "producer"]
    observed = table["native/" + kind + "+script", "producer"]
    delta = tuple(int(observed[k]) - int(native[k]) for k in ("R", "L"))
    retains = PARKED_EVENT_WAKE + len(pairs)
    releases = retains + len(released) - len(native_only_releases)
    if delta != (retains, releases):
        sys.exit(f"{kind}: incremental R/L {delta}, expected {(retains, releases)} for parked worker, "
                 f"pairs={pairs}, additional releases={released}, native-only releases={native_only_releases}")
    objc = len(FOCUS_OBJC_OWNERS) if kind in FOCUS_KINDS else 0
    weak = WINDOW_WEAK_LOOKUPS.get(kind, ())
    imports = {"oR": objc, "oL": objc, "uR": PARKED_EVENT_WAKE, "uL": PARKED_EVENT_WAKE,
               "wS": len(weak), "wU": 0, "wO": 0, "oRV": 0, "oAV": 0, "cR": 0, "cL": 0}
    for field, allowed in imports.items():
        if int(observed[field]) - int(native[field]) != allowed:
            sys.exit(f"{kind}: {field} at the native boundary differs from its ownership contract: "
                     f"selector owners={FOCUS_OBJC_OWNERS if objc else ()}, weak loads={weak}, one executor wake")
    for field in ("obj", "heap"):
        if int(observed[field]) > int(native[field]):
            sys.exit(f"{kind}: script publication adds {field} to {baseline}: {native} versus {observed}")


def check_catalog_transactions(table):
    placements = tuple(f"{stage} {field}" for stage in ("old", "new") for field in
                       ("monitor list", "visible map", "assigned map", "placement projection lookup"))
    monitor_context = ("context projection lookup", "monitors", "sorted monitors", "topology profile",
                       "configured workspace names", "monitor descriptions", "ranking key path",
                       "monitor settings", "ranking values")
    fixture_buckets = tuple(f"{stage} bucket {monitor} for {workspace}"
                            for stage, assignments in (("old", ("left", "left", "left")),
                                                       ("new", ("left", "left", "right")))
                            for workspace, assigned in enumerate(assignments)
                            for monitor in (("left", "right") if assigned == "right" else ("left",)))
    check_transaction_owners(table, "catalog-bulk", (
        "original observer across settings application", "workspace descriptors across publication",
        *placements, *monitor_context, *fixture_buckets
    ))
    ranked = ("workspace descriptor for monitor resolution", "assignment and fallback projection lookup",
              "sorted monitors", "monitor descriptions", "ranking key path",
              "monitor settings", "ranking values", "first ranked candidate UUID", "second ranked candidate UUID",
              "resolved monitor UUID")
    check_transaction_owners(table, "catalog-ranked", ranked)
    check_transaction_owners(table, "catalog-unavailable", (*ranked, "fallback display UUID"))


def check_native_event_transactions(table):
    for kind in FOCUS_KINDS:
        check_transaction_owners(table, kind, ("controller in the reentrant Foundation notification frame",))
    for kind in ("title", *TITLE_TRANSACTIONS):
        check_transaction_owners(table, kind)
    check_transaction_owners(table, "window.open")
    check_transaction_owners(table, "window.close", native_only_releases=("absent saved workspace name",))
    check_transaction_owners(table, "window.move_to_workspace", (
        "membership callback during a model update", "frame while recording the move",
        "transaction move recorder", "workspace manager during publication", "frame while publishing moves"
    ), ("weak controller lookup", "unowned world lookup for depth", "unowned world lookup for the primary token"))
    check_transaction_owners(table, "window.minimize", ("original minimization observer across commit",))
    check_transaction_owners(table, "window.update_state", (
        "mode change callback", "manager while recording prior mode", "pending settlement observer",
        "manager while publishing settled modes", "prior-mode dictionary iteration", "fullscreen dictionary iteration"
    ), ("weak controller at record", "previous pending observer", "weak controller at settlement",
        "vacated mode dictionary", "vacated fullscreen dictionary"))
    check_transaction_owners(table, "window.fullscreen", ("original fullscreen registration during confirmation",))


def check_named_keys(table):
    fields = tuple(NO_OBSERVER_OWNERSHIP)
    miss = table["named/miss", "producer"]
    if any(int(miss[field]) for field in fields):
        sys.exit(f"named/miss: a key the mode doesn't bind must cost nothing: {miss}")
    for route, control_route in NAMED_KEY_PAIRS:
        named, control = table[route, "producer"], table[control_route, "producer"]
        if int(named["obj"]) or int(named["heap"]) or any(int(named[field]) > int(control[field]) for field in fields):
            sys.exit(f"{route} must allocate nothing and cost no more than {control_route}: {named} against {control}")
    match = table["named/hit", "producer"]
    for phase in PHASES:
        delivered, control = table["named/luau", phase], table["named/luau-control", phase]
        for field in fields:
            extra = int(delivered[field]) - int(control[field])
            allowed = int(match[field]) if phase == "producer" else 0
            if extra > allowed:
                sys.exit(f"named/luau {phase}: delivery through a mode key may add only the matcher's cost, "
                         f"{field} {delivered[field]} against {control[field]} + {allowed}")
    print("named keys: a miss costs nothing; hits, references and the tap cost no more than Window mode; "
          "Luau delivery adds only the matcher")


def check_held_keys(table):
    fields = tuple(NO_OBSERVER_OWNERSHIP)
    idle = tuple(NO_OBSERVER_OWNERSHIP.values())
    for route, expected in (HELD_KEY_COSTS | RELEASE_KEY_COSTS | ONE_SHOT_KEY_COSTS | MODE_CHORD_COSTS).items():
        for phase in PHASES:
            baseline = expected if phase == "producer" else idle
            actual = tuple(int(table[route, phase][field]) for field in fields)
            if actual != baseline:
                sys.exit(f"{route}/{phase}: expected {fields} {baseline}, measured {actual}")
        if int(table[route, "producer"]["VM"]):
            sys.exit(f"{route}: a built-in shortcut must not enter the config VM")


def check_timers(table):
    fields = tuple(NO_OBSERVER_OWNERSHIP)
    idle = tuple(NO_OBSERVER_OWNERSHIP.values())
    heap_index = fields.index("heap")

    def costs(route, phase):
        return tuple(int(table[route, phase][field]) for field in fields)

    for route in TIMER_ROUTES:
        if int(table[route, "config"]["VM"]) != 1:
            sys.exit(f"{route}: each timer must fire once on the config executor")
        for phase in ("producer", "dequeue", "completion"):
            if (route, phase) in {("timer/reads", "dequeue"), ("timer/effect", "completion")}:
                continue
            if costs(route, phase) != idle:
                sys.exit(f"{route}/{phase}: only a declared capture or real effect needs main: {costs(route, phase)}")
    for route, control in DYNAMIC_TIMER_BASELINES.items():
        for phase in PHASES:
            actual, expected = costs(route, phase), costs(control, phase)
            if phase == "config" and route in DYNAMIC_TIMER_CONFIG_HEAPS:
                expected = expected[:heap_index] + (DYNAMIC_TIMER_CONFIG_HEAPS[route],) + expected[heap_index + 1:]
            if actual != expected:
                sys.exit(f"{route}/{phase}: expected {control} {fields} {expected}, measured {actual}")
    for route, expected in TIMER_UNTOUCHED_KEY_CONFIG_COSTS.items():
        actual = costs(route, "config")
        if actual != expected:
            sys.exit(f"{route}/config: expected {fields} {expected}, measured {actual}")
    for route, expected in (TIMER_EDIT_COSTS | TIMER_REARM_COSTS).items():
        for phase in PHASES:
            actual = costs(route, phase)
            allowed = {expected if phase == "config" else idle}
            if route == "timer/refused" and phase == "config":
                allowed.add(TIMER_REFUSED_COLD_TLS)
            if actual not in allowed:
                sys.exit(f"{route}/{phase}: expected {fields} {sorted(allowed)}, measured {actual}")


def check_store(table, output):
    fields = tuple(NO_OBSERVER_OWNERSHIP)
    for phase in PHASES:
        control, function = table["store/control", phase], table["named/luau-control", phase]
        if any(control[field] != function[field] for field in fields):
            sys.exit(f"store/control {phase}: a callback that skips the store must cost what any function key "
                     f"costs: {control} against {function}")
    for route in STORE_ROUTES:
        for phase in PHASES:
            if phase == "config":
                continue
            measured, control = table[route, phase], table["store/control", phase]
            if any(measured[field] != control[field] for field in fields):
                sys.exit(f"{route} {phase}: the store may only cost on the script worker: {measured} against {control}")
        writes = re.search(rf"^store-writes {re.escape(route)} (\d+)$", output, re.M)
        if not writes or int(writes.group(1)) != STORE_WRITES.get(route, 0):
            sys.exit(f"{route} must replace the store file {STORE_WRITES.get(route, 0)} times per callback")
    for route, expected in STORE_NESTED_CONFIG_COSTS.items():
        measured = tuple(int(table[route, "config"][field]) for field in fields)
        if measured != expected:
            sys.exit(f"{route}/config: expected {fields} {expected}, measured {measured}")
    print("store: callbacks that skip it cost what any function key costs; its cost stays on the script worker, "
          "with exact nested-worker costs, one file replacement per changed callback and none otherwise")


def check_marks(table):
    for route, costs in MARK_COSTS.items():
        for phase in ("producer", "dequeue"):
            measured, control = table[route, phase], table["key/idle", phase]
            if any(measured[field] != control[field] for field in NO_OBSERVER_OWNERSHIP):
                sys.exit(f"{route}/{phase}: mark work must start on the config worker: {measured} against {control}")
        for phase, expected in zip(("config", "completion"), costs, strict=True):
            actual = tuple(int(table[route, phase][field]) for field in MARK_COST_FIELDS)
            if actual != expected:
                sys.exit(f"{route}/{phase}: expected {MARK_COST_FIELDS} {expected}, measured {actual}")


def check_gesture_previews(table):
    for route, expected in GESTURE_PREVIEW_COSTS.items():
        actual = tuple(int(table[route, "producer"][field]) for field in MARK_COST_FIELDS)
        if actual != expected:
            sys.exit(f"{route}/producer: expected {MARK_COST_FIELDS} {expected}, measured {actual}")
    print("gesture previews: exact Overview pinch began, changed and ended events, and workspace swipe finger "
          "and settling frame costs")


def check_workspace_actions(table):
    for route in (*WORKSPACE_ACTION_COSTS, WORKSPACE_MOVE_ROUTE):
        for phase in ("producer", "dequeue"):
            measured, control = table[route, phase], table["key/idle", phase]
            if any(measured[field] != control[field] for field in NO_OBSERVER_OWNERSHIP):
                sys.exit(f"{route}/{phase}: workspace work must start on the config worker: {measured} against {control}")
        if int(table[route, "config"]["VM"]) != 1:
            sys.exit(f"{route}: the shortcut callback must enter its VM once")
    for route, costs in WORKSPACE_ACTION_COSTS.items():
        for phase, expected in zip(("config", "completion"), costs, strict=True):
            actual = tuple(int(table[route, phase][field]) for field in WORKSPACE_ACTION_COST_FIELDS)
            if actual != expected:
                sys.exit(f"{route}/{phase}: expected {WORKSPACE_ACTION_COST_FIELDS} {expected}, measured {actual}")
    for route, expected in NIRI_SCROLL_NATIVE_COSTS.items():
        actual = tuple(int(table[route, "producer"][field]) for field in WORKSPACE_ACTION_COST_FIELDS)
        if actual != expected:
            sys.exit(f"{route}/producer: expected {WORKSPACE_ACTION_COST_FIELDS} {expected}, measured {actual}")
    focus, move = table["workspace/focus-noop", "config"], table[WORKSPACE_MOVE_ROUTE, "config"]
    for field in ("R", "L", "obj", "heap"):
        if int(move[field]) != int(focus[field]):
            sys.exit(f"{WORKSPACE_MOVE_ROUTE}: staging a move must cost what a focus does, "
                     f"{field} {move[field]} against {focus[field]}")
    for route, native in WORKSPACE_NATIVE_ROUTES.items():
        flex, alone = table[route, "completion"], table[native, "producer"]
        if int(flex["obj"]) != int(alone["obj"]):
            sys.exit(f"{route}: applying from Flex must create only the native action's objects, "
                     f"{flex['obj']} against {alone['obj']}")


def check_rule_apply(table):
    fields = ("R", "L", "obj", "heap", "bR", "bL")
    for target, (config, completion, native) in RULE_APPLY_COSTS.items():
        route = f"rule/apply-{target}"
        for phase in ("producer", "dequeue"):
            measured = table[route, phase]
            control = table[RULE_APPLY_CONTROL, phase]
            if any(measured[field] != control[field] for field in NO_OBSERVER_OWNERSHIP):
                sys.exit(f"{route}/{phase}: rule work must start on the config worker: {measured} against {control}")
        for key, expected in (
            ((route, "config"), config),
            ((route, "completion"), completion),
            ((f"native/rule-apply-{target}", "producer"), native),
        ):
            measured = tuple(int(table[key][field]) for field in fields)
            if measured != expected:
                sys.exit(f"{key}: expected {fields} {expected}, measured {measured}")


def check_shell_controls(table):
    fields = MARK_COST_FIELDS
    for phase, expected in zip(PHASES, SHELL_CONTROL_BASELINE, strict=True):
        measured = tuple(int(table[SHELL_CONTROL, phase][field]) for field in fields)
        if measured != expected:
            sys.exit(f"{SHELL_CONTROL}/{phase}: expected {fields} {expected}, measured {measured}")
    for action, (config, completion, native) in SHELL_CONTROL_COSTS.items():
        route = f"shell/{action}"
        if int(table[route, "config"]["VM"]) != 1 or int(table[route, "completion"]["VM"]) != 0:
            sys.exit(f"{route}: applying a shell action must not reenter the config VM")
        for phase in ("producer", "dequeue"):
            measured, control = table[route, phase], table[SHELL_CONTROL, phase]
            if any(measured[field] != control[field] for field in NO_OBSERVER_OWNERSHIP):
                sys.exit(f"{route}/{phase}: shell actions must stage on the config worker")
        for key, expected in (
            ((route, "config"), config),
            ((route, "completion"), completion),
            ((f"native/shell-{action}", "producer"), native),
        ):
            if expected is None:
                continue
            measured = tuple(int(table[key][field]) for field in fields)
            if measured != expected:
                sys.exit(f"{key}: expected {fields} {expected}, measured {measured}")


def check_widget_flex(table):
    fields = tuple(NO_OBSERVER_OWNERSHIP)
    empty = tuple(NO_OBSERVER_OWNERSHIP.values())

    def costs(route, phase):
        return tuple(int(table[route, phase][field]) for field in fields)

    for (route, phase), expected in WIDGET_EXACT_COSTS.items():
        actual = costs(route, phase)
        if actual != expected:
            sys.exit(f"{route}/{phase}: expected {fields} {expected}, measured {actual}")
    for route in WIDGET_SHELL_ROUTES:
        if any(costs(route, phase) != empty for phase in PHASES if phase != "config"):
            sys.exit(f"{route}: widget worker handling should be confined to its own actor")
        if int(table[route, "config"]["VM"]) != 0:
            sys.exit(f"{route}: widget handling may not enter Flex")
    for route in ("widget/worker-flex-full", "widget/worker-flex-retired"):
        if costs(route, "config") != costs("widget/worker-flex-click", "config"):
            sys.exit(f"{route}: the outcome on main may not change the widget worker's handoff")
    for route in WIDGET_FLEX_REFUSALS:
        if any(costs(route, phase) != empty for phase in PHASES if phase != "producer"):
            sys.exit(f"{route}: a refused widget request may not enqueue Flex work")
        if route != "widget/flex-full" and costs(route, "producer") != empty:
            sys.exit(f"{route}: a failed or retired widget request may not reach Flex admission")
    for phase in PHASES[1:]:
        if costs("widget/flex-click", phase) != costs(WIDGET_PALETTE_CONTROL, phase):
            sys.exit(f"widget/flex-click/{phase}: admitted work must match the palette route")
    print("widget Flex: Shell and Flex phases are measured separately, and only live admitted work enters Flex")


def check_layout_events(table):
    fields = tuple(NO_OBSERVER_OWNERSHIP)
    idle = tuple(NO_OBSERVER_OWNERSHIP.values())
    for route, expected in LAYOUT_DORMANT_COSTS.items():
        for phase in PHASES:
            baseline = expected if phase == "producer" else idle
            actual = tuple(int(table[route, phase][field]) for field in fields)
            if actual != baseline:
                sys.exit(f"{route}/{phase}: expected {fields} {baseline}, measured {actual}")
    for phase in PHASES:
        dormant = table["layout/dormant-tick", phase]
        subscribed = table["layout/subscribed-tick", phase]
        if any(dormant[field] != subscribed[field] for field in NO_OBSERVER_OWNERSHIP):
            sys.exit(f"layout/subscribed-tick/{phase}: sampling borders must cost the same with or without a listener")
    for route, control, summary in (
        ("layout/unchanged", "layout/dormant-full", "layout/summary"),
        ("layout/interactive-subscribed", "layout/dormant-full", "layout/summary"),
        ("layout/interactive-tabbed-subscribed", "layout/interactive-tabbed-dormant", "layout/summary-tabbed"),
    ):
        for field in ("obj", "heap"):
            baseline = int(table[control, "producer"][field])
            inherited = int(table[summary, "producer"][field])
            if int(table[route, "producer"][field]) > baseline + inherited:
                sys.exit(f"{route}: an unchanged scene must allocate only its native baseline and one summary")
    enqueue = table["layout/enqueue", "producer"]
    if any(int(enqueue[field]) for field in RESIDENT_EVENT_MAIN_STORAGE):
        sys.exit("layout/enqueue: queueing the event must reuse resident storage without a read snapshot")
    for route in LAYOUT_CHANGES:
        for phase in ("dequeue", "config", "completion"):
            actual, direct = table[route, phase], table["layout/enqueue", phase]
            if any(actual[field] != direct[field] for field in NO_OBSERVER_OWNERSHIP):
                sys.exit(f"{route}/{phase}: scene publication must deliver one ordinary layout event")


def check_native_events(table, output):
    fields = tuple(NO_OBSERVER_OWNERSHIP)
    empty = tuple(NO_OBSERVER_OWNERSHIP.values())

    def check(route, phase, control=None):
        expected = NATIVE_EVENT_EXACT_COSTS.get((control or route, phase), empty)
        measured = tuple(int(table[route, phase][field]) for field in fields)
        if measured != expected:
            sys.exit(f"{route}/{phase}: expected {fields} {expected}, measured {measured}")

    app_system_controls = {
        "app/ingress-dormant": "app/ingress-control",
        "app/drain-dormant": "app/drain-control",
        "system/wake-listened": "system/sleep-listened",
    }
    for route in (*APP_ACTIVATION_ROUTES, *SYSTEM_EVENT_ROUTES):
        for phase in PHASES:
            check(route, phase, app_system_controls.get(route))

    mask_counts = {
        route: (int(stored), int(taken)) for route, stored, taken in re.findall(
            r"^masks/(filter/\S+) stored=(\d+) taken=(\d+)$", output, re.M
        )
    }
    for path in EVENT_FILTER_PATHS:
        for variant in EVENT_FILTER_VARIANTS:
            route = f"filter/{path}-{variant}"
            for phase in PHASES:
                control = f"filter/{path}-control" if variant in ("hit", "partial") else None
                check(route, phase, control)
            expected = (1, 1) if variant == "partial" else (0, 0)
            if mask_counts.get(route) != expected:
                sys.exit(f"{route}: expected {expected} sample mask transfers, measured {mask_counts.get(route)}")
    print("native events: exact dormant, unfiltered, hit, miss and partial routes, with sample mask transfers measured")


def check_window_geometry(table, output):
    fields = tuple(NO_OBSERVER_OWNERSHIP)
    empty = tuple(NO_OBSERVER_OWNERSHIP.values())
    queries = {
        route: tuple(map(int, counts)) for route, *counts in re.findall(
            r"^queries/(geometry/\S+) tasks=(\d+) deferred=(\d+) drag=(\d+) terminal=(\d+)$", output, re.M
        )
    }
    if queries != WINDOW_GEOMETRY_QUERIES:
        sys.exit(f"Geometry task and query counts: expected {WINDOW_GEOMETRY_QUERIES}, measured {queries}")
    for route in WINDOW_GEOMETRY_QUERIES:
        for phase in PHASES:
            measured = tuple(int(table[route, phase][field]) for field in fields)
            if phase == "producer":
                expected = WINDOW_GEOMETRY_PRODUCER_COSTS[route]
            elif route in WINDOW_GEOMETRY_DELIVERY_ROUTES:
                expected = WINDOW_GEOMETRY_DELIVERY_COSTS[phase]
            else:
                expected = empty
            if measured != expected:
                sys.exit(f"{route}/{phase}: expected {fields} {expected}, measured {measured}")
    print("window geometry: exact dormant, app move, native write and drag costs, with terminal task and query counts")


def check_shortcut_yield(table, output):
    sizes = re.search(r"^shortcut-yield-expect yielded=(\d+) kept=(\d+)$", output, re.M)
    if not sizes or not all(map(int, sizes.groups())):
        sys.exit("Shortcut yield needs both yielded and kept chords")
    yielded, kept = map(int, sizes.groups())
    expected_calls = {
        "yield/focus-dormant": (0, 0),
        "yield/focus-enter": (0, yielded),
        "yield/focus-unchanged": (0, 0),
        "yield/focus-leave": (yielded, 0),
        "yield/published-enter": (0, yielded),
        "yield/published-leave": (yielded, 0),
        "yield/rebuild": (kept, kept),
        "yield/resume": (kept, 0),
    }
    calls = {
        route: (int(registered), int(unregistered)) for route, registered, unregistered in re.findall(
            r"^registrations/(yield/\S+) registered=(\d+) unregistered=(\d+)$", output, re.M
        )
    }
    if calls != expected_calls:
        sys.exit(f"Shortcut registrations: expected {expected_calls}, measured {calls}")
    empty = tuple(NO_OBSERVER_OWNERSHIP.values())
    for route in SHORTCUT_YIELD_ROUTES:
        for phase in PHASES:
            actual = tuple(int(table[route, phase][field]) for field in NO_OBSERVER_OWNERSHIP)
            if actual != empty:
                sys.exit(f"{route}/{phase}: expected {tuple(NO_OBSERVER_OWNERSHIP)} {empty}, measured {actual}")
    print("shortcut yield: exact focus costs, one registry call per changed chord, rebuild and resume respect yield")


def check_capturing_launches(table, output):
    empty = tuple(NO_OBSERVER_OWNERSHIP.values())
    for route in {route for route, _ in CAPTURE_LAUNCH_COSTS}:
        for phase in PHASES:
            measured = tuple(int(table[route, phase][field]) for field in NO_OBSERVER_OWNERSHIP)
            expected = CAPTURE_LAUNCH_COSTS.get((route, phase), empty)
            if measured != expected:
                sys.exit(f"{route}/{phase}: expected {tuple(NO_OBSERVER_OWNERSHIP)} {expected}, measured {measured}")
    check_launch_processes(output)


def check_launch_processes(output):
    limit = re.search(r"^capture-expect jobs=(\d+)$", output, re.M)
    if not limit:
        sys.exit("Missing launch job fixture limit")
    expected = {"run-capture/complete": 1, "run-capture/cap": 1, "run-capture/refused": int(limit[1])}
    observed = {}
    for route, pipes, spawned, drains, retains, releases, objects, mallocs, foreign in re.findall(
        r"^process/(run-capture/\S+) pipes=(\d+) spawned=(\d+) drains=(\d+) "
        r"retains=(\d+) releases=(\d+) objects=(\d+) mallocs=(\d+) foreign=([\d,]+)$",
        output, re.M,
    ):
        observed[route] = (int(pipes), int(spawned))
        overhead = tuple(map(int, (retains, releases, objects, mallocs, *foreign.split(","))))
        if not int(drains) or any(overhead):
            sys.exit(f"{route}: expected active drains with zero ARC and heap events, measured {drains} drains and {overhead}")
    counts = {route: (2 * jobs, jobs) for route, jobs in expected.items()}
    if observed != counts:
        sys.exit(f"Capturing launch pipe and child counts: expected {counts}, measured {observed}")
    print("capturing launches: two pipes and one child per admitted job, zero ARC and heap events while draining")


def check_placement_admissions(table, output):
    empty = tuple(NO_OBSERVER_OWNERSHIP.values())
    for route in PLACEMENT_ADMISSION_ROUTES:
        reference = "absent" if route == "unmatched" else route
        for phase in PLACEMENT_ADMISSION_PHASES:
            name = f"placement-admission/{route}/{phase}"
            expected = PLACEMENT_ADMISSION_COSTS[reference, phase]
            for scope in PHASES:
                actual = tuple(int(table[name, scope][field]) for field in NO_OBSERVER_OWNERSHIP)
                wanted = expected if scope == "producer" else empty
                if actual != wanted:
                    sys.exit(f"{name}/{scope}: expected {wanted}, measured {actual}")

    work = {
        (kind, route): tuple(map(int, re.findall(r"-?\d+", values)))
        for kind, route, values in re.findall(
            r"^placement-(platform|work|topology)/placement-admission/(\S+) ([^\n]+)$", output, re.M
        )
    }
    expected = {
        (kind, route): PLACEMENT_ADMISSION_WORK[kind, "absent" if route == "unmatched" else route]
        for kind in ("platform", "work", "topology") for route in PLACEMENT_ADMISSION_ROUTES
    }
    if work != expected:
        differences = {key: (value, work.get(key)) for key, value in expected.items() if value != work.get(key)}
        sys.exit(f"Unexpected placement admission work: {differences}, extra routes={work.keys() - expected.keys()}")
    print("placement admissions: exact event, admission, first plan and native frame submission costs")


def check_window_batches(table, output):
    def costs(route, phase):
        return tuple(int(table[route, phase][field]) for field in NO_OBSERVER_OWNERSHIP)

    controls = {**BATCH_PARENT_USER_CODE_COSTS, "batch/absent": BATCH_PARENT_USER_CODE_COSTS["key/idle"]}
    for route in (*BATCH_PARENT_USER_CODE_COSTS, *BATCH_ROUTES):
        for phase, expected in zip(PHASES[:2], BATCH_SHARED_KEY_COSTS, strict=True):
            actual = costs(route, phase)
            if actual != expected:
                sys.exit(f"{route}/{phase}: expected {expected}, measured {actual}")
        expected = controls.get(route, BATCH_CALLBACK_COSTS.get(route))
        actual = tuple(costs(route, phase) for phase in PHASES[2:])
        if actual != expected:
            sys.exit(f"{route} config/completion: expected {expected}, measured {actual}")

    checkpoints = (1 << (len(BATCH_STAGE_NAMES) + 1)) - 1
    refusal_checkpoints = 1 | (1 << len(BATCH_STAGE_NAMES))
    expected_checkpoints = dict(zip(BATCH_ROUTES, (0, checkpoints, checkpoints, refusal_checkpoints), strict=True))
    expected_counts = {
        route: tuple(map(int, counts)) for route, *counts in re.findall(
            r"^batch-expect/(batch/\S+) roots=(\d+) columns=(\d+) windows=(\d+)$", output, re.M
        )
    }
    observed = {
        route: (int(mask), tuple(map(int, counts))) for route, mask, *counts in re.findall(
            r"^batch-work/(batch/\S+) checkpoints=(\d+) roots=(\d+) columns=(\d+) windows=(\d+)$", output, re.M
        )
    }
    if set(expected_counts) != set(BATCH_ROUTES):
        sys.exit(f"Batch fixture projection counts missing: {expected_counts}")
    expected_work = {route: (mask, expected_counts[route]) for route, mask in expected_checkpoints.items()}
    if observed != expected_work:
        sys.exit(f"Batch transaction work: expected {expected_work}, measured {observed}")
    measured_phases = {
        (route, stage): tuple(map(int, counts.split())) for route, stage, counts in re.findall(
            r"^batch-cost/(batch/\S+) (\w+) ([\d ]+)$", output, re.M
        )
    }
    if measured_phases != BATCH_TRANSACTION_COSTS:
        sys.exit(f"Batch transaction stages: expected {BATCH_TRANSACTION_COSTS}, measured {measured_phases}")
    print("window batch: exact callback and transaction-stage costs, projection limited to touched workspaces")


def check_costs(output):
    rows = [line.split() for line in output.splitlines()]
    header = next(row for row in rows if row and row[0] == "route")
    table = {(row[0], row[2]): dict(zip(header, row)) for row in rows if len(row) == len(header)}
    for route in ROUTES:
        for phase in PHASES:
            if (route, phase) not in table:
                sys.exit(f"Missing counter measurement: {route} {phase}")
    check_window_rows(table, output)
    check_named_keys(table)
    check_held_keys(table)
    check_store(table, output)
    check_marks(table)
    check_workspace_actions(table)
    check_rule_apply(table)
    check_shell_controls(table)
    check_widget_flex(table)
    check_layout_events(table)
    check_native_events(table, output)
    check_window_geometry(table, output)
    check_shortcut_yield(table, output)
    check_capturing_launches(table, output)
    check_window_batches(table, output)
    check_placement_admissions(table, output)
    check_gesture_previews(table)
    for route in ("settings/key", "script/plain-key"):
        producer = table[route, "producer"]
        if int(producer["R"]) > NATIVE_RETAIN_CEILING or int(producer["L"]) > NATIVE_RELEASE_CEILING:
            sys.exit(f"{route}: native command ownership exceeded its pre-slice budget: {producer}")
    for route, transfers in WAKE_TRANSFERS.items():
        wake = re.search(rf"^wake/{route} resumes=(\d+) retains=(\d+) releases=(\d+)$", output, re.M)
        if not wake:
            sys.exit(f"Missing continuation ownership measurement for {route}")
        resumes, retains, releases = map(int, wake.groups())
        if (resumes, retains, releases) != (transfers, transfers, transfers):
            sys.exit(f"{route} transfers one task reference for each wake of the parked worker: {wake.group()}")
        phase_ownership = {
            "producer": (transfers, transfers, "Only resuming a parked worker transfers task ownership."),
            "dequeue": (transfers * MAIN_EXECUTOR_JOB_TRANSFER, transfers * MAIN_EXECUTOR_JOB_TRANSFER,
                        "Only an idle worker enters a main-executor job to dequeue."),
            "completion": (MAIN_EXECUTOR_JOB_TRANSFER,
                           MAIN_EXECUTOR_JOB_TRANSFER + CALLBACK_OWNER_RELEASE + CONTROLLER_RELEASE_AFTER_HOP
                           + PARK_EXECUTOR_RELEASE,
                           "The returning job borrows the executor. The worker releases its script owner and controller "
                           "after the hop and its main actor isolation reference when parking."),
        }
        for phase, (retains, releases, reason) in phase_ownership.items():
            counts = table[route, phase]
            if (int(counts["R"]), int(counts["L"])) != (retains, releases):
                sys.exit(f"{route}/{phase}: expected {retains}/{releases}, got {counts['R']}/{counts['L']}. {reason}")
    for phase, extra_retains, extra_releases in (
        ("producer", CAPTURED_STRING_OWNERS, 0),
        ("dequeue", CAPTURED_STRING_OWNERS, 0),
        ("completion", 0, CAPTURED_STRING_OWNERS),
    ):
        owned = table["key/owned-busy", phase]
        scalar = table["key/busy", phase]
        if (int(owned["R"]) > int(scalar["R"]) + extra_retains
                or int(owned["L"]) > int(scalar["L"]) + extra_releases):
            sys.exit(f"key/owned-busy/{phase}: the captured bundle and workspace "
                     f"can each transfer one owner at the queue and executor boundaries: {owned}")
    for route, (stored, displaced) in TITLE_OWNER_TRANSFERS.items():
        producer = table[route, "producer"]
        wake = int(route in TITLE_IDLE_WAKE)
        expected = (wake + stored, wake + displaced, 0, 0)
        actual = tuple(int(producer[field]) for field in ("R", "L", "obj", "heap"))
        if actual != expected:
            sys.exit(f"{route}: only the idle wake and the payload's heap-backed strings transfer ownership. "
                     f"Expected {expected}, measured {actual}.")
        for phase in ("dequeue", "completion"):
            if any(int(table[route, phase][field]) for field in ("obj", "heap")):
                sys.exit(f"{route}/{phase}: the resident worker already owns its slot and frame")
    for route, baseline in NATIVE_TITLE_PRODUCER_AT_DCDFF9956.items():
        actual = tuple(int(table[route, "producer"][field]) for field in ("R", "L", "obj", "heap"))
        if any(current > previous for current, previous in zip(actual, baseline)):
            sys.exit(f"{route}: native AX title publication exceeds its accepted baseline {baseline}: {actual}")
    for kind in STATE_AND_EDGE_KINDS:
        for phase in PHASES:
            absent = table["absent/" + kind, phase]
            if any(int(absent[field]) for field in NO_OBSERVER_OWNERSHIP):
                sys.exit(f"{kind}/{phase}: an absent registration must do no script work: {absent}")
        for phase in ("producer", "dequeue", "completion"):
            counts = table["event/" + kind, phase]
            if any(int(counts[field]) != cost for field, cost in RESIDENT_EVENT_MAIN_STORAGE.items()):
                sys.exit(f"{kind}/{phase}: activation supplies the queue and worker storage: {counts}")
        if int(table["event/" + kind, "config"]["VM"]) != 1:
            sys.exit(f"{kind}: the subscribed callback must enter its VM once")
        pairs = PARKED_EVENT_WAKE + (REENTRANT_WORKSPACE_REMOVAL_OBSERVER if kind == "workspace.removed" else 0)
        counts = table["event/" + kind, "producer"]
        if any(int(counts[k]) != pairs for k in ("R", "L")):
            sys.exit(f"{kind}: only the wake and a removal observer across native commit may transfer: {counts}")
    for route in MULTIWORD_ROUTES:
        counts = table[route, "producer"]
        wake = PARKED_EVENT_WAKE if route == "ancestry/publication" else 0
        released = wake + (DISCARDED_NATIVE_EVENT_NIL_RELEASE if route == "ancestry/all-excluded" else 0)
        if any(int(counts[k]) != expected for k, expected in
               {"R": wake, "L": released, **RESIDENT_EVENT_MAIN_STORAGE}.items()):
            sys.exit(f"{route}: only the wake or the discarded payload's nil release may appear: {counts}")
    for phase in ("dequeue", "config", "completion"):
        excluded = table["ancestry/all-excluded", phase]
        if any(int(excluded[k]) for k in NO_OBSERVER_OWNERSHIP):
            sys.exit(f"An event excluded by every listener keeps the worker parked: {excluded}")
    if int(table["ancestry/publication", "config"]["VM"]) != 1:
        sys.exit("Only the listener outside both occupied ancestry words may run")
    for kind, owners in DYNAMIC_EVENT_STRINGS.items():
        counts = table["owned/" + kind, "producer"]
        if any(int(counts[k]) != v for k, v in RESIDENT_EVENT_MAIN_STORAGE.items()):
            sys.exit(f"{kind}: moving existing {', '.join(owners)} into a slot needs no new storage: {counts}")
        if (int(counts["R"]), int(counts["L"])) != (PARKED_EVENT_WAKE + len(owners), PARKED_EVENT_WAKE):
            sys.exit(f"{kind}: only the wake and {', '.join(owners)} cross delivery: {counts}")
    check_native_event_transactions(table)
    check_catalog_transactions(table)
    for route in (*CALLBACK_DISPATCH_ROUTES, *COMMAND_SELECTORS, *MARK_COSTS):
        if int(table[route, "config"]["VM"]) != 1:
            sys.exit(f"{route}: the shortcut callback must enter its VM once")
    by_name = table["move/by-name", "config"]
    for route in ("move/neighbor", "move/floating-frame"):
        staged = table[route, "config"]
        for field in ("R", "L", "obj", "heap"):
            if int(staged[field]) != int(by_name[field]):
                sys.exit(f"{route}: staging a window table must cost what a workspace name does, "
                         f"{field} {staged[field]} against {by_name[field]}")
    for mixed, plain, modified, unmodified in MIXED_READ_EVENTS:
        for field in SHARED_LISTENER_FIELDS:
            shared = int(table[mixed, "config"][field]) - int(table[plain, "config"][field])
            alone = int(table[modified, "config"][field]) - int(table[unmodified, "config"][field])
            if shared != alone:
                sys.exit(f"{mixed}: a read modifier on a shared list must cost the listener without it nothing, "
                         f"{field} +{shared} beside it against +{alone} alone. {SCRIPT_WORKER_MALLOCS}")
        for route in (mixed, plain, modified, unmodified):
            for phase in ("producer", "dequeue", "completion"):
                counts = table[route, phase]
                if int(counts["obj"]) or int(counts["heap"]):
                    sys.exit(f"{route}/{phase}: a warm shared capture needs no main-thread storage: {counts}")
    for (route, baseline), (budget, reason) in CALLBACK_COMMAND_BUILDS.items():
        for field, allowed in budget.items():
            extra = int(table[route, "config"][field]) - int(table[baseline, "config"][field])
            if extra != allowed:
                sys.exit(f"{route}: expected {field} {allowed:+d} over {baseline}, got {extra:+d}. {reason}")
    for route in (*PLACEMENT_CAPTURES, *FOCUS_TARGET_CAPTURES):
        counts = table[route, "producer"]
        if int(counts["obj"]) or int(counts["heap"]):
            sys.exit(f"{route}: a declared singleton read fills the warm snapshot without allocating: {counts}")
    for route in COLUMN_CAPTURES:
        counts = table[route, "producer"]
        if int(counts["obj"]) or int(counts["heap"]):
            sys.exit(f"{route}: a warm columns capture with held or excluded windows allocates nothing: {counts}")
    excluded_details = table["capture/details-excluded", "producer"]
    if int(excluded_details["obj"]) or int(excluded_details["heap"]):
        sys.exit(f"A warm details capture reuses storage when a window is excluded: {excluded_details}")
    list_details = table["capture/list-details", "producer"]
    if int(list_details["obj"]) or int(list_details["heap"]):
        sys.exit(f"A warm workspace and monitor details capture reuses storage: {list_details}")
    for route in MARK_CAPTURES:
        mark_capture = table[route, "producer"]
        if int(mark_capture["obj"]) or int(mark_capture["heap"]):
            sys.exit(f"{route}: a warm marks capture reuses storage: {mark_capture}")
    for route in (*SAVED_READ_CAPTURES, *SHELL_CAPTURES):
        capture = table[route, "producer"]
        if int(capture["obj"]) or int(capture["heap"]):
            sys.exit(f"{route}: a warm apps, rules or shell capture reuses storage: {capture}")
    for route in BAR_READ_CAPTURES:
        capture = table[route, "producer"]
        if int(capture["obj"]) or int(capture["heap"]):
            sys.exit(f"{route}: a warm workspace bar capture reuses storage: {capture}")
    for small, large in BAR_READ_SIZES:
        fewer, more = table[small, "producer"], table[large, "producer"]
        grown = {field: (fewer[field], more[field]) for field in fewer
                 if field not in ("route", "native-control", "phase") and int(more[field]) > int(fewer[field])}
        if grown:
            sys.exit(f"{large}: more bar windows must add no ARC, allocations or VM entries over {small}: {grown}")
    for capture, engine in COLUMN_EDITS:
        edit, rebuild = table[capture, "producer"], table[engine, "producer"]
        for field in ("obj", "heap"):
            if int(edit[field]) != int(rebuild[field]):
                sys.exit(f"{capture}: after a structural edit a columns capture allocates only the caches the next "
                         f"layout pass rebuilds, {field} {edit[field]} against {engine} {rebuild[field]}")
    def config_delta(route, baseline):
        return {k: int(table[route, "config"][k]) - int(table[baseline, "config"][k]) for k in ("R", "L", "obj", "heap")}
    declared_read = config_delta("key/placement", "key/no-placement")
    staged_action = config_delta("key/dispatch-window", "key/idle")
    for route in FOCUS_TARGET_EVENTS:
        for phase in ("producer", "dequeue", "completion"):
            counts = table[route, phase]
            if int(counts["obj"]) or int(counts["heap"]):
                sys.exit(f"{route}/{phase}: the read and the refused focus check need no main-thread storage: {counts}")
        extra = config_delta(route, "event/workspace.active")
        budget = {k: declared_read[k] + staged_action[k] for k in extra}
        if any(extra[k] != budget[k] for k in ("obj", "heap")) or any(extra[k] > budget[k] for k in ("R", "L")):
            sys.exit(f"{route}: the record and a checked focus may cost only a declared read plus a staged "
                     f"window action on the config thread: {extra} against {budget}")
    def counts(route):
        return {k: v for k, v in table[route, "producer"].items() if k not in ("route", "native-control", "phase")}
    if counts("capture/placement-mutated") != counts("capture/placement"):
        sys.exit("capture/placement-mutated: a structural change must not add placement read cost")
    for route in ("capture/no-placement", "capture/no-focus-target", "capture/no-marks"):
        if counts(route) != counts("capture/fixed"):
            sys.exit(f"{route}: an undeclared read must cost nothing")
    if counts("capture/no-apps-or-rules") != counts("capture/app-rule-control"):
        sys.exit("capture/no-apps-or-rules: populated apps and saved rules must cost nothing when undeclared")
    if counts("capture/no-workspace-bar") != counts("capture/workspace-bar-control"):
        sys.exit("capture/no-workspace-bar: populated bar windows must cost nothing when undeclared")
    if counts("capture/no-shell") != counts("capture/shell-control"):
        sys.exit("capture/no-shell: a published shell report must cost nothing when undeclared")
    small_shell, capped_shell = SHELL_CAPTURES
    if counts(small_shell) != counts(capped_shell):
        sys.exit(f"{capped_shell}: widget rows must add no ownership traffic over {small_shell}")
    for route in ("capture/workspace-8", "capture/windows-200", *PLACEMENT_CAPTURES, *FOCUS_TARGET_CAPTURES,
                  "capture/marks-ordering", *MARK_CAPTURES, *SAVED_READ_CAPTURES, *BAR_READ_CAPTURES,
                  *SHELL_CAPTURES):
        if not re.search(rf"^snapshot-bytes {re.escape(route)} [1-9][0-9]*$", output, re.M):
            sys.exit(f"Missing snapshot byte count for {route}")
    check_timers(table)
    for route, (budget, ownership) in EXACT_COSTS.items():
        for metric, allowed in budget.items():
            actual = int(table[route][metric])
            if actual != allowed:
                sys.exit(f"{route}: expected {metric}={allowed}, got {actual}. {ownership}")


GITHUB_DEBUGGER_BASELINE_SECONDS = 67


def debugger_output(lldb, binary, fixture, option, commands, *, deadline):
    args = [lldb, "--batch"]
    for command in commands:
        args.extend(("-o", command))
    print(f"Starting LLDB probe {option}", flush=True)
    remaining = None if deadline is None else deadline - time.monotonic()
    if remaining is not None and remaining <= 0:
        sys.exit(f"LLDB time budget exhausted before {option}")
    try:
        result = subprocess.run(args + ["--", binary, fixture, option], timeout=remaining,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    except subprocess.TimeoutExpired as error:
        output = (error.stdout or b"").decode(errors="replace")
        sys.exit(f"LLDB probes exceeded {GITHUB_DEBUGGER_BASELINE_SECONDS}s during {option}\n{output}")
    if result.returncode or "exited with status = 0" not in result.stdout:
        sys.exit(result.stdout)
    return result.stdout


def check_workspace_result_reads(binary, probe):
    output = probe("--workspace-keys", (
        "settings set target.inline-breakpoint-strategy always",
        f'breakpoint set -s {binary.name} -f CommandHandler+Actions.swift -m false -p "controller[.]activeWorkspace[(][)]" -G true',
        "breakpoint set -s libScriptARC.dylib -n script_arc_end -G true",
        'breakpoint command add -o "breakpoint list 1" 2',
        "run",
    ))
    previous = 0
    samples = []
    checked = set()
    for line in output.splitlines():
        if hit := re.match(r"^1: source regex = .*?hit count = (\d+)", line):
            count = int(hit[1])
            samples.append(count - previous)
            previous = count
            continue
        fields = line.split()
        if len(fields) < 3 or fields[0] not in WORKSPACE_KEYS or fields[2] != "producer":
            continue
        route = fields[0]
        expected = int(route.endswith("-switch"))
        if not samples or any(reads != expected for reads in samples):
            sys.exit(f"{route}: expected {expected} command-result reads per press, got {samples}\n{output}")
        checked.add(route)
        samples.clear()
    if checked != WORKSPACE_KEYS:
        sys.exit("Missing workspace command-result samples\n" + output)
    print("workspace result reads: zero on a no-op, one on an ordinary switch, for each key and cache state")


def line_probe(source, marker):
    path = Path("Sources/OmniWM/Core/Config") / source
    lines = [number for number, line in enumerate(path.read_text().splitlines(), 1) if marker in line]
    if len(lines) != 1:
        sys.exit(f"{path}: expected one probe line containing {marker!r}, found {lines}")
    return f"-f {source} -l {lines[0]} -m false"


def check_delivery(binary, probe):
    probes = [
        '-f ConfigScriptEventObservers+WindowState.swift -p "let event = ConfigScriptWindowTitle"',
        '-f ConfigScriptCallbackQueue.swift -p "let key = WindowStateKey.window\\(\\.windowTitle,"',
        line_probe("ConfigScriptReadSnapshot.swift", "let limit = sections * ConfigScriptSnapshot.byteLimit"),
    ]
    commands = ["settings set target.inline-breakpoint-strategy always"]
    for location in probes:
        commands.append(f"breakpoint set -s {binary.name} {location} -G true")
    listing = "breakpoint list " + " ".join(str(i) for i in range(1, len(probes) + 1))
    commands += [
        "breakpoint set -n script_arc_checkpoint", "run", listing,
        "continue", listing, "continue",
    ]
    output = probe("--observe-delivery", commands)
    reports = re.findall(re.escape("(lldb) " + listing) + r"\n(.+?)(?=\(lldb\) continue)", output, re.S)
    if len(reports) != 2:
        sys.exit(output)
    read_counts = re.search(r"delivery-expect dormant=(\d+) subscribed=(\d+)", output)
    if not read_counts:
        sys.exit("Missing delivery fixture expectations\n" + output)
    for label, report, publications in zip(("dormant", "subscribed"), reports, map(int, read_counts.groups())):
        counts = []
        for number in range(1, len(probes) + 1):
            hits = re.findall(rf"^\s+{number}\.\d+:.*?, resolved, hit count = (\d+)", report, re.M)
            if not hits:
                sys.exit("Unresolved script delivery probe\n" + report)
            counts.append(sum(map(int, hits)))
        print(f"delivery/{label} payloads={counts[0]} enqueues={counts[1]} snapshots={counts[2]}")
        expected = [publications, publications, int(publications > 0)]
        if counts != expected:
            sys.exit(f"{label} expected {expected}, observed {counts}\n" + report)


def check_detail_platform_reads(probe):
    probes = (
        ("AX", "AXUIElementCopyAttributeValue"),
        ("SkyLight", "SLSMainConnectionID"),
        ("WindowBounds", "SLSGetWindowBounds"),
        ("WindowQuery", "SLSWindowQueryWindows"),
        ("CGDisplayBounds", "CGDisplayBounds"),
    )
    scopes = ("calibration", "cold", "warm", "layout-cold", "layout-warm")
    commands = [f'breakpoint set -n "{symbol}" -G true' for _, symbol in probes]
    commands += [
        "breakpoint set -s libScriptARC.dylib -n script_arc_begin",
        "breakpoint set -s libScriptARC.dylib -n script_arc_end",
        "run",
        'expression -l objc++ -- (unsigned long)[(Class)(void*)objc_getClass("NSScreen") '
        'methodForSelector:(SEL)(void*)sel_registerName("screens")]',
        "breakpoint set -a $0 -G true",
        'expression -l objc++ -- (unsigned long)[(Class)(void*)objc_getClass("NSRunningApplication") '
        'methodForSelector:(SEL)(void*)sel_registerName("runningApplicationWithProcessIdentifier:")]',
        "breakpoint set -a $1 -G true",
    ]
    numbers = list(range(1, len(probes) + 1)) + [len(probes) + 3, len(probes) + 4]
    labels = [label for label, _ in probes] + ["NSScreen", "NSRunningApplication"]
    listing = "breakpoint list " + " ".join(map(str, numbers))
    for _ in scopes:
        commands.extend((listing, "continue", listing, "continue"))
    output = probe("--details-platform", commands)
    reports = re.findall(re.escape("(lldb) " + listing) + r"\n(.+?)(?=\(lldb\) continue)", output, re.S)
    if len(reports) != 2 * len(scopes):
        sys.exit("Missing detail platform scope boundaries\n" + output)

    def hits(report, number):
        matches = re.findall(rf"^\s+{number}\.\d+:.*?, resolved, hit count = (\d+)", report, re.M)
        if not matches:
            sys.exit("Unresolved detail platform probe\n" + report)
        return sum(map(int, matches))

    for scope, before, after in zip(scopes, reports[::2], reports[1::2]):
        counts = [hits(after, number) - hits(before, number) for number in numbers]
        report = " ".join(f"{label}={count}" for label, count in zip(labels, counts))
        if not (all(count > 0 for count in counts) if scope == "calibration" else not any(counts)):
            sys.exit(f"details/platform/{scope}: {report}\n{output}")
        print(f"details/platform/{scope}: {report}")


if __name__ == "__main__":
    check_costs(Path(sys.argv[4]).read_text())
    lldb, binary, fixture = map(Path, sys.argv[1:4])
    deadline = time.monotonic() + GITHUB_DEBUGGER_BASELINE_SECONDS if os.getenv("GITHUB_ACTIONS") == "true" else None
    probe = partial(debugger_output, lldb, binary, fixture, deadline=deadline)
    check_delivery(binary, probe)
    check_workspace_result_reads(binary, probe)
    check_detail_platform_reads(probe)
