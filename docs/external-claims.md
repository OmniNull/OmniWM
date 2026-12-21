# External resource claims

OmniWM can leave selected displays and windows alone when another local tool owns
them. The tool does not need to be named in OmniWM. Any process that implements
this contract receives the same behavior.

The protocol name is `omniwm.external-claims`. Version 1 is described here.
The standalone model lives in `Sources/OmniWMExternalClaims`.

**Implementation status:** this branch implements version 1 of this protocol.
The model, session store, reservations, display filtering, window withholding,
write guards, frame-settlement return, and acknowledgement barriers are
implemented. The ExternalClaim tests cover the model, storage, gate,
reservations, withholding, and acknowledgements.

Enable the feature in OmniWM's **Advanced** settings. It is off by default. While
off, OmniWM advertises no capability, reads no claim files, and runs no watcher.

## Files and discovery

All files live below:

`~/Library/Application Support/com.barut.OmniWM/external-claims/`

The relative paths are:

- `capability.json`
- `v1/claims/<producer-id>.json`
- `v1/acks/<producer-id>.json`

OmniWM creates its directories with mode `0700`. Claim and acknowledgement files
use mode `0600`. A file must be a regular file owned by the current user, and a
symlink is rejected. Files and arrays are limited to 1 MiB, 256 display entries,
256 display reservations, and 65,536 window entries.

The capability file exists only while claims are enabled:

```json
{
  "protocol": "omniwm.external-claims",
  "versions": [1],
  "session": "5A687D68-7F73-4702-B9C1-813B36804EF2",
  "claimsDirectory": "v1/claims",
  "windowOwnerReservations": true
}
```

A producer reads the capability before using this transport. It must check that
the capability still exists and carries a supported version before every action
that relies on a claim. A missing capability withdraws cached authority.
`windowOwnerReservations` is present on providers that support the optional
window-owner reservation described below. A missing or false value means the
producer must not rely on that field.

OmniWM creates a new session UUID whenever the feature starts. A claim must echo
that session. Files from an older session have no authority. The producer must
read the new capability and republish its current ownership.

## Claim document

Each process launch uses one fresh producer UUID. Its claim file is named
`<producer-id>.json`, and `producer.id` must match the filename. Every
`<producer-id>` used in claim or acknowledgement paths is the uppercase
`UUID.uuidString` form. Use that exact form for the claim filename and when
looking up its acknowledgement. The producer writes a complete file to a
dot-prefixed temporary file in the claims directory, closes it, and atomically
renames it over its final name. It never edits a claim file in place. Removing
its file withdraws all of its claims.

```json
{
  "protocol": "omniwm.external-claims",
  "version": 1,
  "session": "5A687D68-7F73-4702-B9C1-813B36804EF2",
  "producer": {
    "id": "4E2BD994-4F81-47B0-A31A-C1E17A58B392",
    "pid": 7421,
    "startTime": { "seconds": 1790000000, "microseconds": 123456 },
    "name": "A local tool"
  },
  "generation": 12,
  "displayReservations": [
    {
      "token": "E8F22EAC-AC44-40B9-AF78-565F67174C91",
      "vendorID": 21331,
      "productID": 1,
      "serialNumber": 32,
      "name": "Local tool display E8F22EAC"
    }
  ],
  "displays": [
    { "id": 42, "uuid": "D732D7B2-D1B1-4EAA-990B-7E059EE5F394" }
  ],
  "windows": [
    { "id": 9001, "ownerPID": 8123 }
  ],
  "windowOwnerReservations": [
    { "token": "6F1C20D4-37AE-42EF-BDDF-4E4387939DE6", "ownerPID": 8123 }
  ]
}
```

- `producer.pid` and `producer.startTime` must identify the live process. The
  start time comes from `proc_pidinfo` with `PROC_PIDTBSDINFO`. A heartbeat or
  short expiry is not used. Idle and paused producers keep their claims.
- `producer.name` is display text only. It never affects a decision.
- `generation` starts at one and increases for every accepted replacement.
  An older or equal generation does not replace the accepted document.
- Unknown fields are ignored. Unknown protocol names or versions are rejected.
  Invalid replacements leave the last valid document in place.
- Duplicate entries collapse to a set. A malformed document does not partially
  apply. A missing file is an explicit withdrawal.
- Claims are additive across live producers. Withdrawing one producer never
  withdraws another producer's claim.

OmniWM rechecks liveness while any producer exists. A dead producer loses its
claims even when its file remains.

## Displays

A display claim matches a current display only when both `id` and `uuid` match.
When a display exposes no UUID, a claim without `uuid` matches by ID. OmniWM
compares against the raw display UUID before it discards ambiguous duplicate
UUIDs for its internal display records.

A direct claim for a display that is not connected is reported as
`displayNotPresent` in the acknowledgement's `skipped` list. A claim whose `id`
is connected with a different UUID is reported as `displayMismatch`. These
checks use the direct display claim, so a live display reservation cannot make
a mismatched direct claim appear applied.

The current main display is never claimed. OmniWM reports a request for it as
`mainDisplay` in the acknowledgement's `skipped` list. The exception is
re-evaluated when the main display changes. OmniWM refreshes the
acknowledgement for the same generation when the main display or a display's
matching status changes.

An effective display claim removes that display before workspace assignment,
Niri viewport creation, bars, borders, and workspace homes. OmniWM only filters
inside its own process. It does not create, move, or remove a CoreGraphics
display. A late claim is treated as a logical disconnect and uses the normal
topology planner. Removing the claim is a logical reconnect. Settings are not
rewritten.

### Reservations

A reserved display may not exist yet. A producer registers the descriptor tuple
it will pass to `CGVirtualDisplayDescriptor` and the exact display name:

```json
{
  "token": "E8F22EAC-AC44-40B9-AF78-565F67174C91",
  "vendorID": 21331,
  "productID": 1,
  "serialNumber": 32,
  "name": "Local tool display E8F22EAC"
}
```

A match requires every supplied identifier and the exact name. The name should
include a fresh random token, because different producers can use the same
descriptor tuple.

A token binds only when exactly one newly appearing, unbound display matches it
and that display matches exactly one pending token. Two candidate displays for
one token are ambiguous. Two tokens sharing the same matches are ambiguous.
Ambiguous and already-present matches are refused with
`ambiguousDisplayReservation` or `alreadyPresent`. Once bound, a token keeps
that display for the session, even if another matching display appears later.

Publish the reservation before creating the display and wait for its
acknowledgement. Create only the named display, then add its real `id` and
`uuid` to `displays` and keep the reservation in the same generation. Wait for
that acknowledgement before omitting the reservation.

A bound display that becomes the main display is reported as `mainDisplay` and
becomes eligible again. A binding lasts only for the capability session. A
producer without reservable descriptor attributes can only use the late-claim
path, which briefly admits the display before removing it from managed topology.

## Windows

A window entry matches a current window when both `id` and `ownerPID` match.
`ownerPID` is the application that owns the window, which can differ from the
producer's process. OmniWM binds an accepted claim to the concrete AX window
reference that exists at acceptance.

A claim for a window that is not in the WindowServer inventory is reported as
`windowNotPresent`. A known window whose AX reference is not available yet stays
pending, and acknowledgement waits. A bound window keeps the binding until the
window closes or its claim ends. Closing a bound window retires the binding even
when the file still lists the ID. To claim a later window that reuses that ID,
first publish a generation that omits the ID, wait for its acknowledgement, then
add the new ID in a later generation.

A claimed window stays out of `WindowState`, workspace indexes, Niri and Dwindle
layouts, focus history, scratchpad state, borders, Overview, bars, and the
window switcher. An already-managed window is removed in one transaction without
being hidden, minimized, closed, raised, or moved. OmniWM cancels queued frame,
park, focus, activation, SkyLight ordering, raise, minimize, and fullscreen work
for it. The write gates recheck the claim when queued work starts.

When a claim ends, OmniWM waits for the window to settle on an eligible display.
A previously managed window prefers its recorded workspace and mode while that
workspace still exists. OmniWM otherwise returns to ordinary classification.
The remaining layout is restored by the normal layout refresh.

### Display-based admission hold

A new, untracked window whose center lies on an effectively claimed display is
provisionally withheld before an exact window claim or a matching owner
reservation exists. This covers the gap between starting an application and
installing its process-wide reservation. The main display, unclaimed displays,
and already managed windows are never held this way. A missing or unusable
window frame cannot be matched by display.

An exact window claim or a live owner reservation takes over the provisional
hold. Without either, the hold ends after five seconds. A later accepted claim
snapshot that still does not claim the window also ends it. The window then
uses the ordinary release and adoption path: once its frame settles, or after
a bounded wait, it returns to ordinary classification and the normal layout
refresh runs. A rescan does not put that released window back into a
provisional hold. A replacement AX window at the same window token starts a
new admission decision with its own lifetime.

### New-window owner reservations

The optional `windowOwnerReservations` array reserves the next windows an
application instance will create. Each entry has a producer-owned `token` and
the application's `ownerPID`. Publish it in a generation and wait for its
acknowledgement before asking the application to open a window. The
acknowledgement confirms that OmniWM installed the reservation in its admission
gate. The application process must be running when OmniWM first accepts the
reservation. The reservation binds to that process launch. After the process
exits, a reused PID does not inherit the reservation. An unavailable process
is reported as `ownerInstanceUnavailable` in `skipped` and the reservation
withholds nothing.

The reservation affects only windows entering OmniWM's topology for the first
time while the reservation is live. It does not hide, remove, or stop
OmniWM from managing a window that was already tracked when the reservation was
accepted. An admitted window stays held until a normal window claim covers it
or the owner reservation ends. Removing the reservation needs no wait.
OmniWM checks the reservation before deferring a new window that appeared on an
inactive native Space, so that deferral does not let the window enter a managed
workspace before its claim arrives.
Reservations grant no authority over windows that already exist, and they do
not survive a new capability session. A producer republishes current
reservations with the rest of its ownership in the new session.

## Acknowledgements and ordering

OmniWM writes acknowledgements atomically to `v1/acks/<producer-id>.json`:

```json
{
  "protocol": "omniwm.external-claims",
  "version": 1,
  "session": "5A687D68-7F73-4702-B9C1-813B36804EF2",
  "producerID": "4E2BD994-4F81-47B0-A31A-C1E17A58B392",
  "generation": 12,
  "state": "applied",
  "skipped": [
    { "kind": "display", "id": 1, "reason": "mainDisplay" }
  ]
}
```

A skipped entry can identify a display by `id`, a display reservation by
`token`, or a window by `id` and `ownerPID`. The `reason` is one of `mainDisplay`,
`windowNotPresent`, `ambiguousDisplayReservation`, `alreadyPresent`, or another
diagnostic reason. A producer acts on a resource only when the acknowledgement
has the current session, its exact generation, and `state: "applied"`, and the
resource is not listed in `skipped`.

Filesystem publication alone is not a barrier. After adding ownership, wait for
that acknowledgement before moving a window or creating a reserved display. A
missing or old acknowledgement means the dependent action must not run. A higher
generation supersedes a pending wait. Removing a claim needs no wait. An
acknowledgement has no authority after the capability disappears.

OmniWM writes `applied` only after the new snapshot is installed in every write
gate, previously managed claimed windows have left layout and visible surfaces,
display changes have left the managed topology, and relevant queued work has
reached a terminal result. Invalid documents or unsupported versions produce no
acknowledgement.

On disable or clean shutdown, OmniWM removes the capability first, then removes
acknowledgements, releases ownership, and stops the watcher. It never deletes
producer claim files. Enabling again starts a new session.

## Diagnostics

`omniwmctl query external-claims` returns a read-only summary. It includes the
protocol version, whether claims are enabled, the session, revision, active
producers, requested and effective displays, refused main displays,
reservations, bound window claim count, and not-yet-bound window entries. It
does not return window titles, images, or frames.

## Limits

Claims coordinate same-user tools. They provide no security isolation. A
same-user process can already use Accessibility, and a producer that claims too
much can hide the user's windows.

Windows outside OmniWM management, such as some panels and help windows, remain
under their application's control and can still appear on a claimed display.
Return layout is best effort. A Niri tab or width survives only while its host
column exists. A restart forgets which workspace a held window used.

The protocol needs a running OmniWM and a producer that waits. A producer that
times out and moves a window anyway gets the old race. A window claim binds one
existing instance and never reserves a future window ID. OmniWM still requires
macOS 26 or later, Apple Silicon, and separate Spaces.
