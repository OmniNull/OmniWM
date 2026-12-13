#!/usr/bin/env python3

import argparse
from collections import Counter, defaultdict
from decimal import Decimal
import json
import math
from pathlib import Path
from typing import NamedTuple, Optional


NS_PER_SECOND = 1_000_000_000
NS_PER_MS = 1_000_000
TICK_ROUNDING_NS = NS_PER_MS // 2
RAISE_CASE = "raise-all-floating"
SLIDE_CASE = "workspace-slide"
WORKSPACE_TRACE = "Trackpad Scroll Trace"
ENDPOINTS = {
    "reply": "t_reply_ns",
    "focus event": "t_focus_event_ns",
    "active workspace event": "t_active_ws_event_ns",
    "fixture key": "t_fixture_key_ns",
    "fixture active": "t_fixture_active_ns",
    "fixture visible": "t_fixture_visible_ns",
    "fixture placed": "t_fixture_placed_ns",
    "order verified": "t_order_verified_ns",
    "complete": "t_complete_ns",
}
TRACE_SECTIONS = {
    "Event Intake Timing": ("kind", "enqueued_ns", "start_ns", "end_ns"),
    "Main Thread AX Spans": ("op", "outcome", "start_ns", "end_ns"),
    "Animation Tick Timing": ("t", "disp", "interval"),
    "Main Run Loop Activity": ("kind", "start_ns", "end_ns"),
    "Window Focus Dispatch": ("pid", "win", "enqueued_ns", "start_ns", "end_ns", "completed_ns"),
    "Worker Retry Raise": ("pid", "win", "posted_ns", "start_ns", "waited_ns", "raise_start_ns", "end_ns", "raised"),
}


class Block(NamedTuple):
    attempts: list
    diagnostics: Counter
    deltas: Optional[dict]
    metrics_problem: Optional[str]
    traced_latency: bool


def distribution(values):
    if not values:
        return None
    ordered = sorted(values)
    count = len(ordered)
    return count, ordered[math.ceil(count * 0.50) - 1], ordered[math.ceil(count * 0.95) - 1], ordered[-1]


def format_ms(values):
    stats = distribution(values)
    if stats is None:
        return "n=0  unavailable"
    count, median, tail, largest = stats
    return f"n={count}  p50={median:.3f}  p95={tail:.3f}  max={largest:.3f} ms"


def trial_duration_ms(start, end):
    if start is not None and end is not None and end >= start:
        return (end - start) / NS_PER_MS
    return None


def endpoint_samples(trials, start_field, end_field):
    durations = (
        trial_duration_ms(trial.get(start_field), trial.get(end_field))
        for trial in trials if trial["outcome"] == "verified"
    )
    return [duration for duration in durations if duration is not None]


def rearmed(trials):
    return any(trial.get("t_rearm_start_ns") is not None for trial in trials)


def cycle_start(trial):
    rearm = trial.get("t_rearm_start_ns")
    return trial.get("t_send_ns") if rearm is None else rearm


def latency_samples(trials, case):
    samples = {label: endpoint_samples(trials, "t_send_ns", key) for label, key in ENDPOINTS.items()}
    if case == RAISE_CASE or rearmed(trials):
        samples["re-arm"] = endpoint_samples(trials, "t_rearm_start_ns", "t_rearm_end_ns")
    return samples


def rate_window(trials):
    if not trials or any(trial["outcome"] in {"invalid", "skipped"} for trial in trials):
        return None
    starts = [cycle_start(trial) for trial in trials]
    ends = [trial.get("t_complete_ns") for trial in trials]
    if None in starts or None in ends:
        return None
    if any(end < start for start, end in zip(starts, ends)):
        return None
    elapsed = max(ends) - min(starts)
    if elapsed <= 0:
        return None
    return sum(trial["outcome"] == "verified" for trial in trials), elapsed


def trace_fields(section, line):
    words = line.split()
    raw = dict(word.split("=", 1) for word in words if "=" in word)
    if section == WORKSPACE_TRACE:
        if words[1:2] == ["workspace-presentation"] and raw["renderer"] == "preview":
            return {"t_ns": int(raw["observedNs"]), "action": raw["action"]}
        return None
    row = {key: raw[key] for key in TRACE_SECTIONS[section]}
    for key, value in row.items():
        if key.endswith("_ns") or key in {"pid", "win", "disp"}:
            row[key] = None if value == "unknown" and key == "enqueued_ns" else int(value)
    if section == "Main Thread AX Spans":
        row["minimum_us"] = raw.get("minimum_us")
    elif section == "Animation Tick Timing":
        row["t_ns"] = int(Decimal(row["t"]) * NS_PER_SECOND)
        row["interval_ms"] = float(row["interval"].removesuffix("ms"))
        row["flags"] = frozenset(word for word in words if "=" not in word)
    return row


def read_trace(lines):
    sections = {}
    problems = []
    section = None
    for line_number, line in enumerate(lines, start=1):
        line = line.strip()
        if line.startswith("== ") and line.endswith(" =="):
            section = line[3:-3]
            if section == "Trace Data Truncated":
                problems.append("trace truncated (byte budget)")
            if section in TRACE_SECTIONS or section == WORKSPACE_TRACE:
                sections.setdefault(section, [])
        elif line.startswith("incomplete=true "):
            problems.append(f"{section}: {line}")
        elif line and line != "none" and section in sections:
            try:
                row = trace_fields(section, line)
                if row is not None:
                    sections[section].append(row)
            except (ArithmeticError, KeyError, ValueError):
                problems.append(f"{section}: malformed record at line {line_number}")
    missing = TRACE_SECTIONS.keys() - sections.keys()
    if missing:
        problems.append(f"missing trace sections: {', '.join(sorted(missing))}")
    return sections, problems


def workspace_route(trial, command, sections):
    if trial["case"] != SLIDE_CASE:
        return None
    if WORKSPACE_TRACE not in sections:
        return "unknown (missing workspace trace)"
    began = None
    for row in sections[WORKSPACE_TRACE]:
        if not command["start_ns"] <= row["t_ns"] <= command["end_ns"]:
            continue
        action = row["action"]
        if action in {"began", "chained", "chain-fallback"}:
            began = action
        elif action in {"committed", "committed-background"}:
            if began == "began":
                return "keyboard preview"
            if began == "chained":
                return "keyboard preview (chained)"
    observed = trial.get("t_active_ws_event_ns")
    if observed is not None and trial["t_send_ns"] <= observed <= trial["t_complete_ns"]:
        return "immediate switch"
    return "unknown (no destination witness)"


def attributable_attempt(trial, sections):
    start, complete = trial.get("t_send_ns"), trial.get("t_complete_ns")
    if start is None or complete is None or complete < start:
        return None, "missing or invalid trial bounds"
    reply = trial.get("t_reply_ns")
    commands = []
    for row in sections["Event Intake Timing"]:
        enqueued = row["enqueued_ns"]
        arrival = row["start_ns"] if enqueued is None else enqueued
        if row["kind"] == "ipc-command" and start <= arrival <= (complete if reply is None else reply):
            commands.append(row)
    if len(commands) != 1:
        return None, "no matching IPC intake" if not commands else "ambiguous IPC intake"
    command = commands[0]
    end = max(complete, command["end_ns"])
    target = trial.get("target") or {}

    def target_rows(section, origin):
        return [
            row for row in sections[section]
            if row["pid"] == target.get("pid") and row["win"] == target.get("window")
            and start <= row[origin] <= end
        ]

    spans = [row for row in sections["Main Thread AX Spans"] if start <= row["start_ns"] <= end]
    busy_ns = sum(
        max(0, min(end, row["end_ns"]) - max(start, row["start_ns"]))
        for row in sections["Main Run Loop Activity"] if row["kind"] == "busy"
    )
    ticks, boundary_ticks = [], []
    for row in sections["Animation Tick Timing"]:
        earliest, latest = row["t_ns"] - TICK_ROUNDING_NS, row["t_ns"] + TICK_ROUNDING_NS
        if start <= earliest and latest <= end:
            ticks.append(row)
        elif latest >= start and earliest <= end:
            boundary_ticks.append(row)
    return {
        "queue_ms": trial_duration_ms(command["enqueued_ns"], command["start_ns"]),
        "handler_ms": trial_duration_ms(command["start_ns"], command["end_ns"]),
        "busy_ms": busy_ns / NS_PER_MS,
        "spans": spans,
        "ticks": ticks,
        "boundary_ticks": boundary_ticks,
        "dispatch": target_rows("Window Focus Dispatch", "enqueued_ns"),
        "retry": target_rows("Worker Retry Raise", "posted_ns"),
        "workspace_route": workspace_route(trial, command, sections),
    }, None


def read_block_attribution(path, trials):
    if not path.is_file():
        return [], ["trace file missing"]
    with path.open(encoding="utf-8") as source:
        sections, problems = read_trace(source)
    if problems:
        return [], problems
    attributed, skipped = [], Counter()
    for trial in trials:
        if trial["outcome"] == "invalid":
            continue
        attempt, reason = attributable_attempt(trial, sections)
        if attempt is None:
            skipped[reason] += 1
        else:
            attributed.append(attempt)
    problems = [f"{reason} ({count} attempts)" for reason, count in sorted(skipped.items())]
    return attributed, problems


def print_attribution(attempts):
    routes = Counter(trial["workspace_route"] for trial in attempts if trial["workspace_route"] is not None)
    for route, count in sorted(routes.items()):
        print(f"    workspace route: {route} ({count} attempts)")
    for label, key in (("IPC queue", "queue_ms"), ("IPC handler", "handler_ms"), ("long run-loop busy", "busy_ms")):
        print(f"    {label}: {format_ms([trial[key] for trial in attempts if trial[key] is not None])}")
    spans = defaultdict(list)
    ticks = defaultdict(list)
    boundary = set()
    for attempt in attempts:
        for row in attempt["spans"]:
            spans[row["op"]].append(row)
        for row in attempt["ticks"]:
            ticks[row["disp"]].append(row)
        boundary.update((row["disp"], id(row)) for row in attempt["boundary_ticks"])
    for operation, rows in sorted(spans.items()):
        durations = [(row["end_ns"] - row["start_ns"]) / NS_PER_MS for row in rows]
        failures = sum(row["outcome"] == "failure" for row in rows)
        minimum = rows[0].get("minimum_us")
        floor = f" (lower-bound count, cutoff {minimum} us)" if minimum is not None else ""
        print(f"    {operation}: n={len(rows)}{floor} failures={failures} "
              f"total={sum(durations):.3f} max={max(durations):.3f} ms")
    if not spans:
        print("    main-thread spans: none observed")
    if not ticks and not boundary:
        print("    trace frame gaps: 0 eligible intervals, rate unavailable")
    boundary_counts = Counter(display for display, _ in boundary)
    for display in sorted(ticks.keys() | boundary_counts.keys()):
        rows = ticks[display]
        eligible = [row for row in rows if row["interval_ms"] > 0 or "LONG_GAP" in row["flags"]]
        gaps = sum("LONG_GAP" in row["flags"] for row in eligible)
        missed = sum("COMPLETION_PAST_TARGET" in row["flags"] for row in rows)
        fraction = f"{gaps / len(eligible):.2%}" if eligible else "unavailable"
        print(f"    trace display {display}: {gaps}/{len(eligible)} gaps ({fraction}), "
              f"{missed}/{len(rows)} past target, {boundary_counts[display]} boundary-ambiguous ticks")
        print(f"      intervals: {format_ms([row['interval_ms'] for row in eligible])}")
    for title, key, phases in (
        ("focus dispatch", "dispatch", (("queue", "enqueued_ns", "start_ns"),
                                          ("work", "start_ns", "end_ns"),
                                          ("main hop", "end_ns", "completed_ns"))),
        ("worker retry raise", "retry", (("queue", "posted_ns", "start_ns"),
                                         ("wait", "start_ns", "waited_ns"),
                                         ("raise", "raise_start_ns", "end_ns"))),
    ):
        rows = [row for attempt in attempts for row in attempt[key]]
        if not rows:
            print(f"    {title}: none observed")
            continue
        status = f", raised={sum(row['raised'] == 'true' for row in rows)}" if key == "retry" else ""
        print(f"    {title}: n={len(rows)}{status}")
        for label, start, end in phases:
            values = [(row[end] - row[start]) / NS_PER_MS for row in rows]
            print(f"      {label}: {format_ms(values)}")


def load_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def metric_deltas(directory, case, block):
    paths = [directory / f"{case}-b{block}-{side}.json" for side in ("before", "after")]
    responses = [load_json(path) if path.is_file() else None for path in paths]
    payloads = [
        response["result"]["payload"] if response and response["ok"] and response["result"]["kind"] == "metrics"
        else None for response in responses
    ]
    traced = any(payload is not None and payload.get("traceCaptureActive") is True for payload in payloads)
    if None in responses:
        return None, "metrics snapshots missing", traced
    if None in payloads:
        return None, "metrics query failed", traced
    before, after = [payload["displayTicks"] for payload in payloads]
    names = ("tickCount", "longTimestampGapCount", "completionPastTargetCount")
    deltas = {name: after[name] - before[name] for name in names}
    if any(delta < 0 for delta in deltas.values()):
        return None, "metrics counters reset", traced
    return deltas, None, traced


def print_metrics(deltas, reason):
    if deltas is None:
        print(f"    metrics frame gaps: unavailable ({reason})")
    else:
        print(f"    metrics frame gaps: {deltas['longTimestampGapCount']} gaps, "
              f"{deltas['tickCount']} ticks, {deltas['completionPastTargetCount']} past target "
              "(eligible interval count unavailable)")


def read_run(directory):
    manifest = load_json(directory / "manifest.json")
    groups = defaultdict(lambda: defaultdict(list))
    with (directory / "trials.ndjson").open(encoding="utf-8") as source:
        for line in source:
            if line.strip():
                trial = json.loads(line)
                groups[(trial["case"], trial["pass"])][trial["block"]].append(trial)
    for (case, pass_name), blocks in groups.items():
        for index, records in blocks.items():
            attempts, diagnostics = [], Counter()
            for trial in records:
                reason = trial.get("reason") or "unspecified"
                outcome = trial["outcome"]
                if trial["attempt"] == 0:
                    diagnostics[f"scene setup {outcome}: {reason.removeprefix('setup: ')}"] += 1
                elif reason.startswith("block ended:"):
                    diagnostics[reason] += 1
                elif trial.get("t_send_ns") is None:
                    diagnostics[f"before send {outcome}: {reason}"] += 1
                else:
                    attempts.append(trial)
            deltas, problem, traced = metric_deltas(directory / "metrics", case, index)
            blocks[index] = Block(attempts, diagnostics, deltas, problem, pass_name == "latency" and traced)
    return manifest, groups


def print_trials(case, label, trials, rates):
    verified = sum(trial["outcome"] == "verified" for trial in trials)
    failures = Counter(
        f"{trial['outcome']}: {trial.get('reason') or 'unspecified'}"
        for trial in trials if trial["outcome"] != "verified"
    )
    print(f"  {label}: attempted={len(trials)} verified={verified}")
    for reason, count in sorted(failures.items()):
        print(f"    {count} {reason}")
    print(f"    {'Endpoint (ms)':<23} {'n':>5} {'p50':>10} {'p95':>10} {'max':>10}")
    for endpoint, samples in latency_samples(trials, case).items():
        stats = distribution(samples)
        if stats is None:
            print(f"    {endpoint:<23} {0:>5} {'unavailable':>10}")
            continue
        count, p50, p95, largest = stats
        print(f"    {endpoint:<23} {count:>5} {p50:>10.3f} {p95:>10.3f} {largest:>10.3f}")
    measure = "verified cycles/s (includes re-arm)" if rearmed(trials) else "verified completions/s"
    if rates:
        count = sum(window[0] for window in rates)
        elapsed = sum(window[1] for window in rates) / NS_PER_SECOND
        print(f"    {measure}: {count / elapsed:.3f} ({count} in {elapsed:.3f} s, {len(rates)} blocks)")
    else:
        print(f"    {measure}: unavailable")


def manifest_facts(manifest):
    build = manifest.get("build", {})
    omniwm = manifest.get("omniwm", {})
    return {
        "revision": build.get("revision") or omniwm.get("git_hash") or None,
        "product_sources_modified": build.get("product_sources_modified"),
        "OmniWM executable hash": omniwm.get("executable_sha256") or None,
        "fixture executable hash": manifest.get("fixture_sha256"),
    }


def print_manifest(manifest):
    facts = manifest_facts(manifest)
    facts.update({
        "toolchain": manifest.get("build", {}).get("toolchain"),
        "settings hash": manifest.get("settings_sha256"),
        "displays": manifest.get("displays"),
        "pass": manifest.get("pass"),
        "pacing": f"{manifest['cadence_ms']} ms cadence" if "cadence_ms" in manifest else "back to back",
    })
    for label, value in facts.items():
        if value is None:
            value = "unavailable"
        elif isinstance(value, list):
            value = json.dumps(value, sort_keys=True)
        print(f"{label}: {value}")


def summarize(directory):
    manifest, groups = read_run(directory)
    print_manifest(manifest)
    print("Latency endpoints are command witnesses; p50/p95 use nearest rank on verified samples.")
    print("Trace spans count by start time. Run-loop busy time counts recorded phases of at least 1 ms.")
    if not groups:
        print("No attempts recorded.")
    for (case, pass_name), blocks in sorted(groups.items()):
        print(f"\n{case} / {pass_name}")
        pooled_metrics = Counter()
        pooled_trials = []
        metric_blocks = 0
        pooled_attribution = []
        rates = []
        for index, block in sorted(blocks.items()):
            trials = block.attempts
            if block.traced_latency or not trials:
                print(f"  block {index}: attempted={len(trials)}")
            else:
                rate = None if block.diagnostics else rate_window(trials)
                print_trials(case, f"block {index}", trials, [rate] if rate else [])
                if rate:
                    rates.append(rate)
                pooled_trials.extend(trials)
            for reason, count in sorted(block.diagnostics.items()):
                print(f"    {count} {reason}")
            if block.traced_latency:
                print("    excluded from latency results: traceCaptureActive was true")
                continue
            if not trials:
                continue
            print_metrics(block.deltas, block.metrics_problem)
            if block.deltas is not None:
                pooled_metrics.update(block.deltas)
                metric_blocks += 1
            if pass_name == "attribution":
                path = directory / "traces" / f"{case}-b{index}.log"
                attributed, problems = read_block_attribution(path, trials)
                print(f"    trace joined: {len(attributed)}/{len(trials)} attempts")
                for problem in problems:
                    print(f"    attribution unavailable: {problem}")
                if attributed:
                    print_attribution(attributed)
                    pooled_attribution.extend(attributed)
        if pooled_trials:
            print_trials(case, "pooled", pooled_trials, rates)
        else:
            print("  pooled: no eligible attempts")
        print(f"    metrics coverage: {metric_blocks}/{len(blocks)} blocks")
        print_metrics(pooled_metrics or None, "no block snapshots")
        if pooled_attribution:
            print(f"    trace joined: {len(pooled_attribution)} attempts")
            print_attribution(pooled_attribution)


def comparable_environment(manifest):
    names = ("displays", "os", "hardware", "pass", "blocks", "attempts", "case_order", "seed", "cadence_ms",
             "onscreen_normal_windows_at_start", "clock")
    environment = {key: manifest.get(key) for key in names}
    environment["settings"] = manifest.get("settings_sha256"), manifest.get("settings")
    environment["toolchain"] = manifest.get("build", {}).get("toolchain")
    return environment


def differing_fields(before, after):
    return ", ".join(key for key in before if before[key] != after[key]) or "none"


def compare(before, after):
    before_manifest, before_groups = read_run(before)
    after_manifest, after_groups = read_run(after)
    differences = differing_fields(comparable_environment(before_manifest), comparable_environment(after_manifest))
    print(f"Manifest differences: {differences}")
    print(f"Build differences: {differing_fields(manifest_facts(before_manifest), manifest_facts(after_manifest))}")
    print("Pooled verified endpoint deltas B − A (ms)")
    for group in sorted(before_groups.keys() | after_groups.keys()):
        print(f"\n{group[0]} / {group[1]}")
        if group not in before_groups or group not in after_groups:
            print("  unavailable (missing from one run)")
            continue
        samples = []
        for label, groups in (("A", before_groups), ("B", after_groups)):
            blocks = groups[group].values()
            excluded = sum(block.traced_latency for block in blocks)
            if excluded:
                print(f"  run {label}: excluded {excluded} latency blocks with traceCaptureActive=true")
            trials = [trial for block in blocks if not block.traced_latency for trial in block.attempts]
            samples.append(latency_samples(trials, group[0]))
        a, b = samples
        for endpoint in [*a, *(name for name in b if name not in a)]:
            before_samples, after_samples = a.get(endpoint, []), b.get(endpoint, [])
            first, second = distribution(before_samples), distribution(after_samples)
            coverage = f"n={len(before_samples)}→{len(after_samples)}"
            if first is None or second is None:
                print(f"  {endpoint}: {coverage} unavailable")
                continue
            _, p50, p95, largest = (new - old for old, new in zip(first, second))
            print(f"  {endpoint}: {coverage} p50={p50:+.3f}  p95={p95:+.3f}  max={largest:+.3f}")


def main():
    parser = argparse.ArgumentParser(description="Summarize an OmniWM interaction baseline run.")
    parser.add_argument("run_or_compare", metavar="RUN or compare")
    parser.add_argument("runs", nargs="*", type=Path)
    args = parser.parse_args()
    try:
        if args.run_or_compare == "compare" and len(args.runs) == 2:
            compare(*args.runs)
        elif args.run_or_compare != "compare" and not args.runs:
            summarize(Path(args.run_or_compare))
        else:
            parser.error("expected RUN or compare RUN_A RUN_B")
    except (OSError, KeyError, TypeError, ValueError) as error:
        parser.exit(1, f"Could not summarize run: {error}\n")


if __name__ == "__main__":
    main()
