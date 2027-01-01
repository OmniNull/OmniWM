# Interaction baseline

Development tooling for OmniWM's performance work. It times a fixed set of interactions against an optimized build, so every optimization gets a before and an after. It is not part of the app.

## Build

```bash
Scripts/interaction-baseline/build.sh
```

This builds every product optimized into `.build/interaction-baseline/products` (never into `.build/out`, which a running development OmniWM launches from), then the driver and the two fixture apps into `.build/interaction-baseline/bin`. It ends by checking that every request the driver sends matches what `omniwmctl` sends, byte for byte.

## Run

Timing needs an idle machine. Pause other work first.

```bash
.build/interaction-baseline/bin/interaction-baseline run --quit-running-omniwm
```

- Without `--quit-running-omniwm` the tool refuses to start while an OmniWM runs. With it, OmniWM is asked to quit normally, never by a signal.
- The benchmark OmniWM uses its own settings, state and IPC socket inside a fresh run folder, so your settings and saved state are not touched. Its settings turn on IPC, workspace slides and floating windows in the workspace bar; without the last one OmniWM publishes no `windows-changed` event when a floating window appears or closes. It does manage your open windows while it runs. Start your own OmniWM again afterwards.
- macOS checks window control and keyboard access for the app that launches the tool, such as your terminal. Follow the [first-launch steps](https://omniwm.app/guides/install/#first-launch-setup) for that app. Keep "Displays have separate Spaces" as your own OmniWM expects it.
- Fixture windows open on empty workspaces of the main display. Focus and raise cases are skipped while a floating window that is not a fixture sits on any visible workspace, since it would change the scene. Before each raise block the tool also asks OmniWM for its own visible windows, through a short trace capture, and skips the block if one of them is a utility window the command would raise.
- The default latency pass runs three blocks of 40 attempts per case. `--pass attribution` repeats the blocks with OmniWM's trace capture on, and keeps one trace per block. `--cases`, `--blocks`, `--attempts` and `--seed` narrow a run.
- `--cadence-ms N` starts each block's attempts in fixed slots N ms apart, the way a person repeats a key, instead of back to back. Each attempt still runs its checks and re-arm when its slot starts and only then sends, so the actual spacing between commands varies a little; the trials record each slot and send. If an attempt is still running when the next slot starts, the block ends there and records the missed slot.
- `--borders off` starts the benchmark OmniWM with window borders turned off, as a control run. The manifest keeps the settings and their hash.

## Read the results

```bash
python3 Scripts/interaction-baseline/summarize.py .build/interaction-baseline/runs/<run>
python3 Scripts/interaction-baseline/summarize.py compare <run A> <run B>
```

Each run folder holds `manifest.json` (revision, toolchain, displays, settings), `trials.ndjson` (one record per attempt), `events.ndjson` (every IPC event and fixture callback), `metrics/` (OmniWM's metrics before and after each block), `traces/` (attribution pass) and `logs/`.

## Attribute focus and frame writes

Run the same cases with the same seed, pacing and display setup on both revisions. For example, after building each revision and following the desktop precautions above, run

```bash
.build/interaction-baseline/bin/interaction-baseline run --pass attribution --cadence-ms 251 --seed 1 --quit-running-omniwm
python3 Scripts/interaction-baseline/summarize.py .build/interaction-baseline/runs/<run>
```

Read the per-block and pooled distributions alongside their sample counts. `compare` still compares verified command endpoints. Trace capture adds overhead, so use the latency pass to measure the change in those endpoints.

Both new sections use the target PID and window number of each attempt with a unique IPC intake. Their observation window runs from send through the later of completion and handler return. A matching window and time alone cannot establish which command caused the work.

- **Focus Pipeline Timing** counts AX fact reads by start time when they returned the target window. Send-to-commit requires a single target activation commit. To measure the cost of building a focus event and the remaining time until receipt, the report matches the trial's receipt timestamp to one focus event in `events.ndjson`, then its ID to one target projection. Missing or ambiguous matches contribute no projection sample. The receipt interval includes work such as encoding and scheduling.
- **AX Write Latency** counts window attempts by completion time, separately for ordinary and park writes. A batch can cover several windows, so the report omits batch totals. Attempt zero counts as skipped. Failures and retries contribute their measured durations, and only first attempts contribute queue time. The total excludes the queue. Phase values can be zero when a step was skipped or rounded down. Closing and SkyLight position writes are outside the recorder's scope.

Coverage counts joined attempts whose trace contains the section. An absent section in an older run is unavailable. An empty one contributes no samples. A truncated trace, ring eviction or malformed timing record invalidates attribution for that block. Command endpoint results remain available.

## Cases

| Case | Command | Verified when |
|---|---|---|
| `focus-same-app-{none,beside,cover}` | `focus left/right` between two windows of one app | OmniWM's focus event names the target and the target window becomes key |
| `focus-cross-app-{none,beside,cover}` | the same, between two apps | as above, and the target app becomes active |
| `raise-all-floating` | `raise-all-floating-windows` after the tile is brought in front of the float, hiding it | the float reports itself visible again, and a window list read within the attempt's deadline has it above the tile; that read is the completion |
| `workspace-slide` | `switch-workspace next/prev` | the active-workspace event names the destination and its window lies wholly on the display or reports itself visible |

Without `--cadence-ms`, attempts run back to back: each command is sent once the previous one is verified. The checks between attempts take window geometry from the fixtures' own reports and leave the IPC `frame` field out of their queries. OmniWM still reads the focused window's bounds and title to build each `focus` event before it sends it, so the focus-event endpoint includes those reads, and every window query still asks the window server whether each model-visible window is ordered in. The tool subscribes to `windows-changed`, whose payload lists every managed window with every field, only while it sets up and tears down a scene, not during attempts. A workspace switch is verified when the destination's window lies wholly on the display, which can come before OmniWM's keyboard preview finishes. Before the next switch the tool waits only until the window it will bring in no longer lies wholly on the display, so that window may still be partly visible and the switch may start while the previous preview runs. The attribution pass shows which route each switch took.

`none`, `beside` and `cover` mean no floating window, one beside the tiles, and one filling the main display's visible area. Before each `cover` attempt the tool brings the float in front of the target tile until the tile reports itself hidden and the window list has the float above it. OmniWM's keyboard navigation leaves a tile below an overlapping floating window, so the target stays covered.

## Limits

- Times run from the command being sent over the socket. A key press also goes through the shortcut path, which this skips.
- The evidence is OmniWM's own and the fixtures' callbacks. It does not observe the screen, so it cannot say when a change became visible.
- OmniWM records several window server calls only from 1 ms, so their counts in the trace are lower bounds.
- Blocked time on the main thread needs Instruments and is not measured here.
- The tool closes its `windows-changed` subscription before a block's attempts, but OmniWM drops the subscriber asynchronously, so payload work already queued may still overlap the first attempt of a block.
