// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

struct FullRescanEvaluatedWindow {
    let candidate: FullRescanWindowCandidate
    let identity: FullRescanCandidateIdentity
    let decision: FullRescanWindowDecision
}

struct FullRescanAdmissionAssignment {
    let workspaceId: WorkspaceDescriptor.ID
    let ruleEffects: ManagedWindowRuleEffects
    let admissionHints: ManagedWindowAdmissionHints
}

struct FullRescanAdmission {
    let assignment: FullRescanAdmissionAssignment
    let refreshedEntry: WindowState?
    let admittedMode: TrackedWindowMode
    let managedReplacementMetadata: ManagedReplacementMetadata
    var initialPlacement: InitialWindowPlacement?
    var resolvedMonitorId: Monitor.ID?
}
