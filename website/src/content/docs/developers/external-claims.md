---
title: External Claims
description: How a local tool can ask OmniWM to leave displays and windows alone, verify a handoff and return them.
---

File protocol v1

External Claims lets a local tool such as Agent Screen manage a virtual display or a particular window while OmniWM continues managing the rest of your desktop. It is off by default. Enable **Settings → General → Let tools borrow windows and displays** in OmniWM.app, or set `general.externalClaimsEnabled = true` in your [settings](/config/settings-reference/). The setting takes effect live.

The file exchange works with IPC disabled. The optional [CLI and IPC queries](/reference/cli/queries/#external-claims) are for inspection. They cannot create or release a claim.

## Discover a session

Run the packaged app. A bare Swift executable lacks the bundle identity that clients use to recognize OmniWM. The provider uses the current user's directory below.

```text
~/Library/Application Support/com.barut.OmniWM/external-claims/
  capability.json
  v1/claims/<PRODUCER-UUID>.json
  v1/acks/<PRODUCER-UUID>.json
```

OmniWM owns the capability and acknowledgement files. Each producer owns its claim file. Keep directories private (`0700`) and files owned by the current user with mode `0600`. Any process with access as that user could publish claims. Enable the feature only for trusted local tools.

Read `capability.json` and check the protocol name, version list and session. An example follows.

```json
{
  "protocol": "omniwm.external-claims",
  "versions": [1],
  "session": "E0B611ED-AAB5-424C-B25C-E89388277F77",
  "claimsDirectory": "v1/claims",
  "windowOwnerReservations": true
}
```

A missing advertisement means the provider is unavailable. Stop relying on old receipts if the session changes or the provider exits. On a new session, read the new capability and republish your complete state. Use canonical uppercase UUIDs for the session, producer ID and file name.

## Publish the complete desired state

Choose a fresh producer UUID for the lifetime of your process. Set `pid` and `startTime` from that process's macOS `proc_bsdinfo` fields `pbi_start_tvsec` and `pbi_start_tvusec`. Replace the example identities with live values. Start at a positive generation and increase it on each change. Write the complete JSON document to a private temporary file in the claims directory, close it and atomically rename it over your producer file.

```json
{
  "protocol": "omniwm.external-claims",
  "version": 1,
  "session": "E0B611ED-AAB5-424C-B25C-E89388277F77",
  "producer": {
    "id": "64F2480A-BCB7-43BA-A202-7388A609E095",
    "pid": 1234,
    "startTime": { "seconds": 1780000000, "microseconds": 217 },
    "name": "Example viewer"
  },
  "generation": 1,
  "displayReservations": [
    { "token": "screen-a", "vendorID": 42, "productID": 1, "serialNumber": 7, "name": "Virtual screen" }
  ],
  "windowOwnerReservations": [
    { "token": "launch-a", "ownerPID": 5678 }
  ],
  "displays": [],
  "windows": []
}
```

All four resource lists are optional. Omitting a list clears it. The producer name is optional.

| List | When to use it |
| --- | --- |
| `displayReservations` | Before creating a display, reserve its vendor, product, serial and name. Wait for acknowledgement before creation. Only a unique new match can bind. A matching display already connected at reservation time is refused. |
| `displays` | For a connected display, supply its numeric Core Graphics `id` and its `uuid` when available. Omit the UUID only if the system has none. OmniWM always retains the main display. |
| `windowOwnerReservations` | If advertised, temporarily defer admission of new windows belonging to a running process. The token binds to that process instance. Wait for acknowledgement before opening the window. A refused token cannot attach to a later process. |
| `windows` | Supply the WindowServer `id` and `ownerPID` of each exact window. This keeps other windows from the same app under normal management. |

Use a distinct token for each reservation. Identical entries in one list count once. If two entries in the same reservation list use one token for different descriptors or owner PIDs, OmniWM rejects the entire update. The previous accepted generation stays in effect. Correct the conflict and republish before acting.

Drop a reservation once its exact replacement is in the same update. For example, generation 2 can replace all four lists above with these two lists while retaining the same protocol, version, session and producer.

```json
{
  "generation": 2,
  "displays": [{ "id": 72, "uuid": "A25040BE-E95D-4617-9F54-DA77F2439CC5" }],
  "windows": [{ "id": 831, "ownerPID": 5678 }]
}
```

OmniWM accepts up to 64 live producers. Each file is limited to 1 MiB, 256 entries in each display list and 65,536 entries in each window list before deduplication. Names and tokens must contain 1–1,024 UTF-8 bytes. Generations are unsigned 64-bit integers. PIDs and window IDs must be positive and fit a signed 32-bit integer. Unknown fields are ignored. Invalid data, stale generations and a failed directory listing leave a live producer's last accepted state in place.

## Verify the acknowledgement

Observe `v1/acks/<PRODUCER-UUID>.json`. Check the protocol, version, session, producer ID, generation and state. A later publication can supersede an earlier one. Wait for your current generation and check `skipped` before acting on a resource.

```json
{
  "protocol": "omniwm.external-claims",
  "version": 1,
  "session": "E0B611ED-AAB5-424C-B25C-E89388277F77",
  "producerID": "64F2480A-BCB7-43BA-A202-7388A609E095",
  "generation": 2,
  "state": "applied",
  "skipped": []
}
```

An applied generation can contain refusals. A skipped entry includes a `kind`, a `reason` and the identifier below.

| Kind | Identifier | Possible reasons |
| --- | --- | --- |
| `display` | `id` | `mainDisplay`, `displayNotPresent`, `displayMismatch` |
| `window` | `id`, `ownerPID` | `windowNotPresent` |
| `reservation` | `token` | `alreadyPresent`, `ambiguousDisplayReservation`, `ownerInstanceUnavailable` or a bound display refusal |

A reservation receipt confirms that OmniWM has recorded the reservation. It cannot guarantee that a future display will match. Recheck the receipt after the display appears. For an exact window, OmniWM detaches the window, drains outstanding work and checks the observed identity and position before acknowledging it. If confirmation is pending, the previous receipt may remain. A timeout is never evidence of a successful transfer.

If a receipt write fails, OmniWM retries only the failed writes with bounded backoff. It checks the current generation and producer process again. Withdrawal, replacement and shutdown invalidate outstanding work. A persistent failure appears in the [diagnostic status](/reference/cli/queries/#external-claims). Wait for a matching receipt even if the status clears.

## Return a window or display

Move a window back to a managed display and omit it from the next generation. Wait for that generation's receipt. A window that still has its center on a claimed display can remain held until a physical frame arrives. OmniWM rechecks the window's identity and uses its previous workspace and mode when possible. Other producers can still hold the same resource.

A display the user has turned off in **Settings > Displays** stays unmanaged after you release it, so move windows to another display first.

To withdraw everything, publish empty lists with a higher generation and wait for acknowledgement before deleting the claim file. Deletion or process exit also withdraws that producer. Disabling External Claims removes the advertisement and returns resources to normal management.

## Implementation notes

The session worker validates files and publishes snapshots. The main actor owns display routing and window handoff. Claimed displays remain obstacles for hidden windows and cannot host a parked window. The manual private API move probe skips held windows.

During transfer, return and ordinary window changes, `WorldStore` reads tiled windows through the workspace and mode index. Each `WindowState` is borrowed only for the synchronous visit. Niri receives the hidden and natively suppressed tokens. Dwindle also retains prior exclusions outside the current tiled membership. This avoids materializing an array of every window and a set of every tiled token. The visit does not change ownership of Accessibility references or window subscriptions.
