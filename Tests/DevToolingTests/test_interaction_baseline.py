from contextlib import redirect_stdout
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("interaction_baseline", ROOT / "Scripts/interaction-baseline/summarize.py")
BASELINE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BASELINE)

NS_PER_MS = 1_000_000
NS_PER_US = 1_000
SEND = 48_000 * NS_PER_MS
REARM = SEND - 4 * NS_PER_MS
ENQUEUED = SEND + NS_PER_MS
HANDLER_START = ENQUEUED + NS_PER_MS
REPLY = HANDLER_START + 2 * NS_PER_MS
HANDLER_END = REPLY + NS_PER_US
COMPLETE = SEND + 70 * NS_PER_MS
WINDOW = 400
PID = 86
DISPLAY = 1
FOCUS_CASE = "focus-same-app-cover"
METRICS_PROTOCOL_VERSION = 23


def trial(case=FOCUS_CASE, pass_name="attribution"):
    return {
        "case": case, "pass": pass_name, "block": 1, "attempt": 1, "direction": "right",
        "source": {"label": "A1", "pid": PID, "window": WINDOW - 1},
        "target": {"label": "A2", "pid": PID, "window": WINDOW},
        "request_id": "focus-right", "reply_status": "executed", "reason": None,
        "t_send_ns": SEND, "t_reply_ns": REPLY, "t_focus_event_ns": REPLY,
        "t_fixture_key_ns": COMPLETE, "t_active_ws_event_ns": None, "t_fixture_active_ns": None,
        "t_fixture_visible_ns": None, "t_fixture_placed_ns": None, "t_order_verified_ns": None,
        "t_complete_ns": COMPLETE,
        "t_rearm_start_ns": None, "t_rearm_end_ns": None, "outcome": "verified",
    }


def intake(sequence=1, enqueued=ENQUEUED, started=HANDLER_START, ended=HANDLER_END):
    queue = "unknown" if enqueued == "unknown" else f"{(started - enqueued) / NS_PER_US:.1f}"
    return (f"seq={sequence} kind=ipc-command pid=0 win=0 enqueued_ns={enqueued} "
            f"start_ns={started} end_ns={ended} queue_us={queue} handler_us={(ended - started) / NS_PER_US:.1f}")


def span(start, end, operation="focus-coverage-query", suffix="", outcome="success"):
    return (f"scope=main-thread-sync t_ns={end} op={operation} pid={PID} win={WINDOW} start_ns={start} end_ns={end} "
            f"total_us={(end - start) / NS_PER_US:.1f} outcome={outcome}{suffix}")


def tick(end, interval_ms, flags=""):
    seconds = end / (NS_PER_MS * 1_000)
    return (f"t={seconds:.3f} effect=2 disp={DISPLAY} interval={interval_ms:.2f}ms expected=16.67ms "
            "entry_slack=10.00ms completion_slack=9.00ms scroll=0.00ms dwindle=0.00ms "
            "closing=0.00ms reconcile=1.00ms total=1.00ms surface=0.000ms "
            f"transaction_scope=0.000ms idle_stop=0.000ms park_audit=0.000ms{flags}")


def run_loop(start, end, sleeping=False):
    kind, before, after = ("sleep", "before-waiting", "after-waiting") if sleeping else (
        "busy", "before-sources", "before-waiting")
    return (f"scope=main-run-loop t_ns={end} kind={kind} from={before} to={after} "
            f"start_ns={start} end_ns={end} total_us={(end - start) / NS_PER_US:.1f} mode=kCFRunLoopDefaultMode")


def dispatch(enqueued, started, ended, completed, pid=PID, window=WINDOW):
    return (f"scope=window-focus-dispatch t_ns={completed} op=private-focus pid={pid} win={window} "
            f"enqueued_ns={enqueued} start_ns={started} end_ns={ended} completed_ns={completed} "
            f"queue_us={(started - enqueued) / NS_PER_US:.1f} total_us={(ended - started) / NS_PER_US:.1f} "
            f"main_hop_us={(completed - ended) / NS_PER_US:.1f}")


def retry(posted, started, waited, raise_start, ended, raised=True):
    return (f"scope=worker-retry-raise t_ns={ended} pid={PID} win={WINDOW} "
            f"posted_ns={posted} start_ns={started} waited_ns={waited} raise_start_ns={raise_start} end_ns={ended} "
            f"queue_us={(started - posted) / NS_PER_US:.1f} wait_us={(waited - started) / NS_PER_US:.1f} "
            f"raise_us={(ended - raise_start) / NS_PER_US:.1f} raised={str(raised).lower()}")


def focus(kind, timing, window=WINDOW, pid=PID):
    return f"capture_gen=2 kind={kind} pid={pid} win={window} {timing}"


def write_attempt(number, at=REPLY, lane="ordinary", window=WINDOW, outcome="success"):
    return (f"scope=ax-ordinary+ax-park closing=excluded skylight-position=excluded t_ns={at} "
            f"trace=1 request=2 pid={PID} bundle=app context=1 lane={lane} submission=1 drain=1 "
            f"event=attempt win={window} attempt={number} queue_us={500 if number == 1 else 0}.0 "
            f"pre_read_us=100.0 size_us=0.0 position_us=350.0 verification_us=50.0 total_us=600.0 outcome={outcome}")


def trace(**overrides):
    sections = {
        "Event Intake Timing": [intake()],
        "Main Thread AX Spans": ["none"],
        "Animation Tick Timing": ["none"],
        "Main Run Loop Activity": ["none"],
        "Window Focus Dispatch": ["none"],
        "Worker Retry Raise": ["none"],
    }
    sections.update(overrides)
    return "\n".join("\n".join([f"== {title} ==", *rows, ""]) for title, rows in sections.items())


def metrics_result(ticks, gaps, late, *, tracing=False):
    return {
        "id": "metrics-check", "kind": "query", "ok": True, "status": "success", "version": METRICS_PROTOCOL_VERSION,
        "result": {
            "kind": "metrics", "payload": {
                "traceCaptureActive": tracing,
                "displayTicks": {"tickCount": ticks, "longTimestampGapCount": gaps, "completionPastTargetCount": late}
            },
        },
    }


class InteractionBaselineTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)

    def write_run(self, name, trials, **manifest):
        directory = self.directory / name
        directory.mkdir()
        (directory / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
        (directory / "trials.ndjson").write_text(
            "\n".join(json.dumps(row) for row in trials), encoding="utf-8")
        return directory

    def test_nearest_rank_and_verified_coverage(self):
        reply_offsets_ms = list(range(1, 21))
        trials = [dict(trial(), t_reply_ns=SEND + ms * NS_PER_MS) for ms in reversed(reply_offsets_ms)]
        trials.append(dict(trial(), outcome="failed", t_reply_ns=SEND, reason="key timeout"))
        trials.append(dict(trial(), outcome="invalid", t_reply_ns=None, reason="wrong scene"))
        trials.append(dict(trial(), t_reply_ns=None))
        samples = BASELINE.latency_samples(trials, FOCUS_CASE)
        self.assertEqual(BASELINE.distribution(samples["reply"]), (
            len(reply_offsets_ms), reply_offsets_ms[len(reply_offsets_ms) // 2 - 1],
            reply_offsets_ms[-2], reply_offsets_ms[-1]))
        self.assertEqual(samples["fixture active"], [])
        self.assertEqual(
            BASELINE.latency_samples([dict(trial(), t_fixture_placed_ns=COMPLETE)], FOCUS_CASE)["fixture placed"],
            [(COMPLETE - SEND) / NS_PER_MS],
        )
        self.assertIsNone(BASELINE.rate_window(trials))

    def test_rate_includes_rearm_and_time_spent_on_failed_attempts(self):
        raised = dict(trial("raise-all-floating"), t_rearm_start_ns=REARM, t_rearm_end_ns=SEND)
        count, elapsed = BASELINE.rate_window([raised])
        self.assertEqual(count, 1)
        self.assertEqual(elapsed, COMPLETE - REARM)
        self.assertEqual(BASELINE.latency_samples([raised], raised["case"])["re-arm"], [(SEND - REARM) / NS_PER_MS])
        covered = dict(trial(), t_rearm_start_ns=REARM, t_rearm_end_ns=SEND)
        self.assertEqual(BASELINE.rate_window([covered]), (1, COMPLETE - REARM))
        self.assertEqual(BASELINE.latency_samples([covered], covered["case"])["re-arm"], [(SEND - REARM) / NS_PER_MS])
        self.assertNotIn("re-arm", BASELINE.latency_samples([trial()], FOCUS_CASE))
        next_send = COMPLETE + NS_PER_MS
        timeout = next_send + (COMPLETE - SEND)
        failed = dict(trial(), t_send_ns=next_send, t_reply_ns=None, t_complete_ns=timeout, outcome="failed")
        self.assertEqual(BASELINE.rate_window([trial(), failed]), (1, timeout - SEND))

    def test_exact_trace_records_join_by_uptime_and_worker_target(self):
        eligible_interval_ms = 18
        long_interval_ms = 34
        first_tick = HANDLER_START + NS_PER_MS
        eligible_tick = first_tick + eligible_interval_ms * NS_PER_MS
        gap_tick = eligible_tick + long_interval_ms * NS_PER_MS
        before_span = span(SEND - 2 * NS_PER_MS, SEND - NS_PER_MS)
        coverage_span = span(HANDLER_START, REPLY, suffix=" count=2")
        failed_ws_span = span(REPLY, COMPLETE, operation="ws-window-bounds",
                              outcome="failure", suffix=" status=1001 minimum_us=1000")
        worker_end = REPLY + NS_PER_MS
        retry_started = COMPLETE - NS_PER_MS
        retry_ended = COMPLETE + NS_PER_MS
        content = trace(**{
            "Main Thread AX Spans": [before_span, coverage_span, failed_ws_span],
            "Animation Tick Timing": [
                tick(first_tick, 0), tick(eligible_tick, eligible_interval_ms),
                tick(gap_tick, long_interval_ms, " LONG_GAP COMPLETION_PAST_TARGET"),
                tick(COMPLETE, eligible_interval_ms),
            ],
            "Main Run Loop Activity": [
                run_loop(SEND - NS_PER_MS, HANDLER_START),
                run_loop(HANDLER_START, REPLY, sleeping=True),
                run_loop(REPLY, COMPLETE + NS_PER_MS),
            ],
            "Window Focus Dispatch": [
                dispatch(ENQUEUED, HANDLER_START, REPLY, worker_end),
                dispatch(ENQUEUED, HANDLER_START, REPLY, worker_end, window=WINDOW - 1),
            ],
            "Worker Retry Raise": [retry(REPLY, retry_started, COMPLETE, COMPLETE, retry_ended, raised=False)],
        })
        sections, problems = BASELINE.read_trace(content.splitlines())
        self.assertEqual(problems, [])
        traced, problem = BASELINE.attributable_attempt(trial(), sections)
        self.assertIsNone(problem)
        self.assertEqual(traced["queue_ms"], (HANDLER_START - ENQUEUED) / NS_PER_MS)
        self.assertEqual(traced["handler_ms"], (HANDLER_END - HANDLER_START) / NS_PER_MS)
        self.assertEqual(traced["busy_ms"], (HANDLER_START - SEND + COMPLETE - REPLY) / NS_PER_MS)
        self.assertEqual(
            [row["op"] for row in traced["spans"]], ["focus-coverage-query", "ws-window-bounds"])
        self.assertEqual([row["t_ns"] for row in traced["ticks"]], [first_tick, eligible_tick, gap_tick])
        self.assertEqual([row["t_ns"] for row in traced["boundary_ticks"]], [COMPLETE])
        self.assertEqual([row["win"] for row in traced["dispatch"]], [WINDOW])
        self.assertEqual([row["end_ns"] for row in traced["retry"]], [retry_ended])
        output = io.StringIO()
        with redirect_stdout(output):
            BASELINE.print_attribution([traced])
        self.assertIn("1/2 gaps (50.00%), 1/3 past target, 1 boundary-ambiguous ticks", output.getvalue())
        self.assertIn("ws-window-bounds: n=1 (lower-bound count, cutoff 1000 us) failures=1", output.getvalue())
        self.assertIn("worker retry raise: n=1, raised=0", output.getvalue())

    def test_only_unambiguous_intake_is_attributed(self):
        known = intake()
        unknown_queue = intake(enqueued="unknown")
        out_of_trial = intake(enqueued=COMPLETE, started=COMPLETE, ended=COMPLETE)
        sections, problems = BASELINE.read_trace(trace(**{
            "Event Intake Timing": [unknown_queue, out_of_trial],
        }).splitlines())
        self.assertEqual(problems, [])
        matched, error = BASELINE.attributable_attempt(trial(), sections)
        self.assertIsNone(error)
        self.assertIsNone(matched["queue_ms"])
        sections, _ = BASELINE.read_trace(trace(**{"Event Intake Timing": [known, unknown_queue]}).splitlines())
        self.assertEqual(BASELINE.attributable_attempt(trial(), sections), (None, "ambiguous IPC intake"))

    def attribution_report(self, sections, events=None):
        directory = self.write_run("attribution", [trial()])
        (directory / "traces").mkdir()
        (directory / "traces" / f"{FOCUS_CASE}-b1.log").write_text(trace(**sections), encoding="utf-8")
        if events is not None:
            (directory / "events.ndjson").write_text("\n".join(map(json.dumps, events)), encoding="utf-8")
        output = io.StringIO()
        with redirect_stdout(output):
            BASELINE.summarize(directory)
        return output.getvalue()

    def test_focus_matches_target_and_links_projection_to_received_event(self):
        read = f"source=focusedWindowChanged origin=probe observation_gen=7 start_ns={ENQUEUED} end_ns={HANDLER_START}"
        projection = f"start_ns={HANDLER_START} end_ns={REPLY - 500 * NS_PER_US}"
        report = self.attribution_report({"Focus Pipeline Timing": [
            focus("ax-fact-read", read), focus("ax-fact-read", read, window="none"),
            focus("ax-fact-read", read, pid=PID + 1), focus("ax-fact-read", read, window=WINDOW + 1),
            focus("activation-commit", f"t_ns={SEND - 1}"), focus("activation-commit", f"t_ns={HANDLER_START}"),
            focus("focus-projection", f"event_id=unrelated start_ns={SEND} end_ns={HANDLER_START}"),
            focus("focus-projection", f"event_id=target {projection}"),
        ]}, [{"channel": "focus", "t_ns": REPLY, "id": "target"},
             {"channel": "response", "t_ns": REPLY, "id": "unrelated"}])
        self.assertIn("AX fact read: n=1  p50=1.000", report)
        self.assertIn("send to activation commit: n=1  p50=2.000", report)
        self.assertIn("matched projection: n=1  p50=1.500", report)
        self.assertIn("projection end to receipt: n=1  p50=0.500", report)

    def test_no_guessing_between_multiple_commits_or_ambiguous_event_receipts(self):
        report = self.attribution_report({"Focus Pipeline Timing": [
            focus("activation-commit", f"t_ns={ENQUEUED}"), focus("activation-commit", f"t_ns={HANDLER_START}"),
            focus("focus-projection", f"event_id=one start_ns={HANDLER_START} end_ns={REPLY}"),
        ]}, [{"channel": "focus", "t_ns": REPLY, "id": name} for name in ("one", "two")])
        self.assertIn("send to activation commit: n=0  unavailable", report)
        self.assertIn("matched projection: n=0  unavailable", report)
        self.assertIn("trace joined: 1/1 attempts", report)

    def test_missing_or_damaged_event_log_keeps_other_timings_and_pooled_coverage(self):
        directory = self.write_run("mixed", [trial(), dict(trial(), block=2)])
        traces = directory / "traces"
        traces.mkdir()
        rows = [focus("activation-commit", f"t_ns={HANDLER_START}"),
                focus("focus-projection", f"event_id=one start_ns={HANDLER_START} end_ns={REPLY}")]
        (traces / f"{FOCUS_CASE}-b1.log").write_text(trace(**{"Focus Pipeline Timing": rows}), encoding="utf-8")
        (traces / f"{FOCUS_CASE}-b2.log").write_text(trace(), encoding="utf-8")
        for events in (None, "{"):
            with self.subTest(events=events):
                if events is not None:
                    (directory / "events.ndjson").write_text(events, encoding="utf-8")
                output = io.StringIO()
                with redirect_stdout(output):
                    BASELINE.summarize(directory)
                report = output.getvalue()
                self.assertEqual("could not read events.ndjson" in report, events is not None)
                pooled = report.split("  pooled:")[-1]
                self.assertIn("target focus pipeline: trace coverage 1/2 attempts", pooled)
                self.assertIn("send to activation commit: n=1  p50=2.000", pooled)
                self.assertIn("matched projection: n=0  unavailable", pooled)

    def test_ax_write_uses_target_completion_lane_and_first_attempt_queue(self):
        report = self.attribution_report({"AX Write Latency": [
            f"t_ns={REPLY} pid={PID} lane=ordinary event=batch count=1 total_us=8000.0",
            write_attempt(0, outcome="failure/suppressed"), write_attempt(1, at=SEND - 1),
            write_attempt(1, at=COMPLETE + 1), write_attempt(1, window=WINDOW - 1),
            write_attempt(1, outcome="failure/sizeWriteFailed(raw=-25205)"), write_attempt(2),
            write_attempt(1, lane="park").replace(" pre_read_us=100.0", ""),
        ]})
        self.assertIn("AX write ordinary: attempts=2 retries=1 failures=1 skipped=1", report)
        self.assertIn("first attempt queue: n=1  p50=0.500", report)
        self.assertIn("total: n=2  p50=0.600", report)
        self.assertIn("position: n=2  p50=0.350", report)
        self.assertIn("AX write park: attempts=1 retries=0 failures=0 skipped=0", report)
        self.assertIn("pre-read: n=0  unavailable", report)

    def test_old_traces_join_and_bad_timing_records_fail_closed(self):
        report = self.attribution_report({})
        self.assertIn("trace joined: 1/1 attempts", report)
        self.assertIn("target focus pipeline: unavailable", report)
        self.assertIn("target AX writes: unavailable", report)
        for section, row in [
            ("Focus Pipeline Timing", focus("ax-fact-read", f"start_ns={REPLY} end_ns={SEND}")),
            ("AX Write Latency", write_attempt(1).replace("600.0", "nan")),
            ("AX Write Latency", write_attempt(1).replace("500.0", "-1")),
        ]:
            with self.subTest(row=row):
                path = self.directory / "bad.log"
                path.write_text(trace(**{section: [row]}), encoding="utf-8")
                attributed, problems = BASELINE.read_block_attribution(path, [trial()])
                self.assertEqual(attributed, [])
                self.assertIn(f"{section}: malformed record", problems[0])

    def test_truncation_or_ring_eviction_rejects_block_attribution(self):
        truncated = trace() + "\n== Trace Data Truncated ==\nreason=byte_budget\n"
        evicted = trace(**{"Worker Retry Raise": ["incomplete=true evicted=1", "none"]})
        path = self.directory / "case.log"
        for contents, reason in (
            (truncated, "trace truncated (byte budget)"),
            (evicted, "Worker Retry Raise: incomplete=true evicted=1"),
        ):
            with self.subTest(reason=reason):
                path.write_text(contents, encoding="utf-8")
                self.assertEqual(BASELINE.read_block_attribution(path, [trial()]), ([], [reason]))

    def test_summary_reports_metrics_counts_and_missing_eligible_intervals(self):
        row = trial(pass_name="latency")
        revision, product, settings = "baseline-revision", "omniwm-executable-hash", "bench-settings-hash"
        display = {"id": DISPLAY, "main": True}
        directory = self.write_run(
            "run", [row], **{"pass": row["pass"], "build": {"revision": revision, "product_sources_modified": []},
                             "omniwm": {"executable_sha256": product}, "settings_sha256": settings,
                             "displays": [display]})
        (directory / "metrics").mkdir()
        before_ticks, observed_ticks = 41, 8
        before_gaps, observed_gaps = 4, 2
        before_late, observed_late = 11, 3
        observations = {
            "before": metrics_result(before_ticks, before_gaps, before_late),
            "after": metrics_result(before_ticks + observed_ticks, before_gaps + observed_gaps,
                                    before_late + observed_late),
        }
        for side, response in observations.items():
            path = directory / "metrics" / f"{row['case']}-b{row['block']}-{side}.json"
            path.write_text(json.dumps(response), encoding="utf-8")
        output = io.StringIO()
        with redirect_stdout(output):
            BASELINE.summarize(directory)
        report = output.getvalue()
        self.assertIn(f"revision: {revision}", report)
        self.assertIn("product_sources_modified: []", report)
        self.assertIn(f"OmniWM executable hash: {product}", report)
        self.assertIn(f"settings hash: {settings}", report)
        self.assertIn(f"displays: {json.dumps([display], sort_keys=True)}", report)
        self.assertIn(f"pass: {row['pass']}", report)
        self.assertIn(f"{row['case']} / {row['pass']}", report)
        self.assertIn("attempted=1 verified=1", report)
        self.assertIn(f"{observed_gaps} gaps, {observed_ticks} ticks, {observed_late} past target "
                      "(eligible interval count unavailable)", report)

    def test_compare_flags_settings_and_endpoint_deltas(self):
        added_ms = 2
        before = self.write_run("before", [trial()], settings="return {}", started_ns=SEND, finished_ns=COMPLETE,
                                displays=[{"id": DISPLAY}], build={"toolchain": "first", "built_at": "earlier"},
                                omniwm={"executable_sha256": "first-build"})
        after = self.write_run("after", [dict(trial(), t_reply_ns=REPLY + added_ms * NS_PER_MS)], started_ns=COMPLETE,
                               finished_ns=COMPLETE + NS_PER_MS, displays=[{"id": DISPLAY + 1}],
                               settings="return {general = {ipcEnabled = true}}",
                               build={"toolchain": "second", "built_at": "later"},
                               omniwm={"executable_sha256": "second-build"})
        output = io.StringIO()
        with redirect_stdout(output):
            BASELINE.compare(before, after)
        self.assertIn("Manifest differences: displays, settings, toolchain\n", output.getvalue())
        self.assertIn("Build differences: OmniWM executable hash\n", output.getvalue())
        self.assertIn(f"reply: n=1→1 p50=+{added_ms:.3f}  p95=+{added_ms:.3f}  max=+{added_ms:.3f}",
                      output.getvalue())

    def test_pacing_is_reported_and_compared(self):
        cadence_ms = 251
        back_to_back = self.write_run("back-to-back", [trial()])
        paced = self.write_run("paced", [trial()], cadence_ms=cadence_ms)
        for directory, pacing in ((back_to_back, "back to back"), (paced, f"{cadence_ms} ms cadence")):
            with self.subTest(pacing=pacing):
                output = io.StringIO()
                with redirect_stdout(output):
                    BASELINE.summarize(directory)
                self.assertIn(f"pacing: {pacing}\n", output.getvalue())
        output = io.StringIO()
        with redirect_stdout(output):
            BASELINE.compare(back_to_back, paced)
        self.assertIn("Manifest differences: cadence_ms\n", output.getvalue())

    def test_compare_reports_endpoints_present_in_one_run(self):
        rearmed = self.write_run("rearmed", [dict(trial(), t_rearm_start_ns=REARM, t_rearm_end_ns=SEND)])
        plain = self.write_run("plain", [trial()])
        for before, after, coverage in ((rearmed, plain, "n=1→0"), (plain, rearmed, "n=0→1")):
            with self.subTest(coverage=coverage):
                output = io.StringIO()
                with redirect_stdout(output):
                    BASELINE.compare(before, after)
                self.assertIn(f"re-arm: {coverage} unavailable", output.getvalue())

    def test_setup_and_abort_records_stay_out_of_attempt_counts(self):
        sent = trial(pass_name="latency")
        no_send = dict(sent, outcome="invalid", t_send_ns=None)
        setup_failure = dict(no_send, attempt=0, block=1, reason="setup: no tiles")
        setup_skip = dict(no_send, attempt=0, block=2, outcome="skipped", reason="setup: foreign float")
        preflight = dict(no_send, attempt=2, block=3, reason="scene: wrong focus")
        aborted = dict(no_send, attempt=3, block=3, reason="block ended: connection lost")
        directory = self.write_run("run", [setup_failure, setup_skip, dict(sent, block=3), preflight, aborted])
        output = io.StringIO()
        with redirect_stdout(output):
            BASELINE.summarize(directory)
        report = output.getvalue()
        self.assertIn("block 1: attempted=0", report)
        self.assertIn("1 scene setup invalid: no tiles", report)
        self.assertIn("block 2: attempted=0", report)
        self.assertIn("1 scene setup skipped: foreign float", report)
        self.assertIn("1 before send invalid: scene: wrong focus", report)
        self.assertIn("1 block ended: connection lost", report)
        self.assertIn("pooled: attempted=1 verified=1", report)
        self.assertIn("verified completions/s: unavailable", report)

    def test_traced_latency_is_excluded_from_summary_and_comparison(self):
        sent = trial(pass_name="latency")
        clean = self.write_run("clean", [sent])
        traced = self.write_run("traced", [sent])
        (traced / "metrics").mkdir()
        case, block = sent["case"], sent["block"]
        path = traced / "metrics" / f"{case}-b{block}-before.json"
        path.write_text(json.dumps(metrics_result(0, 0, 0, tracing=True)), encoding="utf-8")
        output = io.StringIO()
        with redirect_stdout(output):
            BASELINE.summarize(traced)
            BASELINE.compare(clean, traced)
        report = output.getvalue()
        self.assertIn("excluded from latency results: traceCaptureActive was true", report)
        self.assertIn("pooled: no eligible attempts", report)
        self.assertIn("reply: n=1→0 unavailable", report)

    def test_workspace_route_needs_preview_commit_in_the_matched_handler(self):
        def preview(at, action):
            return (f"observedNs={at} workspace-presentation renderer=preview action={action} progress=0.0 "
                    "velocity=none projected=none target=none allowFlick=none")

        destination = dict(trial("workspace-slide"), t_active_ws_event_ns=REPLY)
        startup = preview(SEND - NS_PER_MS, "capture-start")
        began = preview(HANDLER_START, "began")
        chained = preview(HANDLER_START, "chained")
        outside_commit = preview(COMPLETE, "committed")
        inside_commit = preview(REPLY, "committed")
        fallback = preview(HANDLER_END, "chain-fallback")
        physical = f"observedNs={SEND} physical generation=2 slot=0 session=0 timestamp=none fingers=0"
        samples = (
            ([startup, physical, began, inside_commit], destination, "keyboard preview"),
            ([chained, inside_commit], destination, "keyboard preview (chained)"),
            ([startup, began, outside_commit], destination, "immediate switch"),
            ([inside_commit, fallback], destination, "immediate switch"),
            (["none"], dict(destination, t_active_ws_event_ns=None), "unknown (no destination witness)"),
        )
        for rows, attempt, route in samples:
            with self.subTest(route=route):
                sections, problems = BASELINE.read_trace(trace(**{"Trackpad Scroll Trace": rows}).splitlines())
                self.assertEqual(problems, [])
                result, problem = BASELINE.attributable_attempt(attempt, sections)
                self.assertIsNone(problem)
                self.assertEqual(result["workspace_route"], route)
