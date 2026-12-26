import importlib.util
import io
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("canary_release", SOURCE / "Scripts/canary_release.py")
canary_release = importlib.util.module_from_spec(SPEC)
with patch.object(sys, "path", [str(SOURCE / "Scripts"), *sys.path]):
    SPEC.loader.exec_module(canary_release)


def run(args, cwd=None):
    result = subprocess.run(args, cwd=cwd, capture_output=True, text=True)
    if result.returncode != 0:
        raise AssertionError(f"{args} failed: {result.stderr}")
    return result


class GitRepo:
    def __init__(self, path):
        self.path = Path(path)

    def git(self, *args, date=None):
        env = dict(os.environ)
        if date:
            env["GIT_AUTHOR_DATE"] = env["GIT_COMMITTER_DATE"] = date
        result = subprocess.run(
            ["git", "-C", str(self.path), *args],
            capture_output=True,
            text=True,
            env=env,
        )
        if result.returncode != 0:
            raise AssertionError(f"git {args} failed: {result.stderr}")
        return result.stdout.strip()

    def commit(self, message, date=None):
        self.git("commit", "--allow-empty", "-m", message, date=date)

    def change(self, message, *paths):
        for path in paths:
            file = self.path / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(message)
        self.git("add", *paths)
        self.commit(message)

    def tag(self, name, date=None):
        self.git("tag", name, date=date)

    def annotated_tag(self, name, date):
        self.git("tag", "-a", name, "-m", "release", date=date)


class CanaryReleaseTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.repo = GitRepo(tempfile.mkdtemp(dir=self._tmp.name))
        self.repo.git("init", "-q", "--initial-branch=main")
        self.repo.git("config", "user.name", "Test")
        self.repo.git("config", "user.email", "test@example.com")

    def seed_release(self):
        self.repo.commit("c1", date="2026-01-01T12:00:00+00:00")
        self.repo.tag("v0.7.5")

    def test_docs_only_commits_since_the_last_tag_skip(self):
        self.seed_release()
        self.repo.change("docs", "README.md", "website/a.md")
        result = canary_release.check(str(self.repo.path), False)
        self.assertEqual(result["should_skip"], "true")
        self.assertIn("only docs changed since v0.7.5", result["skip_reason"])
        self.assertEqual(canary_release.check(str(self.repo.path), True)["should_skip"], "false")
        self.repo.change("code", "Sources/a.swift")
        self.assertEqual(canary_release.check(str(self.repo.path), False)["should_skip"], "false")

    def test_no_tags_builds(self):
        self.repo.commit("c1")
        self.assertEqual(canary_release.check(str(self.repo.path), False)["should_skip"], "false")

    def test_head_on_stable_or_canary_tag_skips(self):
        self.seed_release()
        with self.subTest(tag="v0.7.5"):
            result = canary_release.check(str(self.repo.path), False)
            self.assertEqual(result["should_skip"], "true")
            self.assertIn("v0.7.5", result["skip_reason"])
        self.repo.commit("c2")
        self.repo.commit("c3")
        self.repo.tag("canary-20261005-0400")
        with self.subTest(tag="canary-20261005-0400"):
            result = canary_release.check(str(self.repo.path), False)
            self.assertEqual(result["should_skip"], "true")
            self.assertIn("canary-20261005-0400", result["skip_reason"])

    def test_commit_after_stable_and_canary_tags_builds(self):
        self.seed_release()
        self.repo.commit("c2")
        with self.subTest(canary_pool="empty"):
            self.assertEqual(canary_release.check(str(self.repo.path), False)["should_skip"], "false")
        self.repo.tag("canary-20261004-0400")
        self.repo.commit("c3")
        with self.subTest(canary_pool="populated"):
            self.assertEqual(canary_release.check(str(self.repo.path), False)["should_skip"], "false")

    def test_force_overrides_skip(self):
        self.seed_release()
        self.assertEqual(canary_release.check(str(self.repo.path), True)["should_skip"], "false")

    def test_newest_tags_gate_independently(self):
        self.seed_release()
        self.repo.commit("c2")
        self.repo.tag("canary-20261004-0400")
        self.repo.commit("c3")
        self.repo.tag("v0.7.6")
        self.repo.commit("c4")
        self.assertEqual(canary_release.check(str(self.repo.path), False)["should_skip"], "false")
        self.repo.commit("c5")
        self.repo.tag("canary-20261005-0400")
        self.assertEqual(canary_release.check(str(self.repo.path), False)["should_skip"], "true")

    def test_annotated_release_tags_pick_newest_release_as_base(self):
        # Release tags are annotated, so committerdate is empty for them; the
        # base must fall back to the tagger date (creatordate), otherwise the
        # choice degrades to a lexicographic name comparison and picks
        # v0.7.9 over v0.7.10.
        self.repo.commit("c1")
        self.repo.annotated_tag("v0.7.9", date="2026-01-01T12:00:00")
        self.repo.commit("c2", date="2026-01-02T12:00:00")
        self.repo.annotated_tag("v0.7.10", date="2026-01-03T12:00:00")
        self.repo.commit("c3")
        text = canary_release.notes(str(self.repo.path))
        self.assertIn("Base tag: `v0.7.10`", text)

    def test_stable_release_after_canary_becomes_notes_base(self):
        self.seed_release()
        self.repo.commit("alpha", date="2026-01-02T12:00:00+00:00")
        self.repo.tag("canary-20261004-0400")
        self.repo.commit("release commit", date="2026-01-03T12:00:00+00:00")
        self.repo.annotated_tag("v0.7.6", date="2026-01-03T18:00:00+00:00")
        self.repo.commit("beta", date="2026-01-04T12:00:00+00:00")
        text = canary_release.notes(str(self.repo.path))
        # The canary tag predates the release that already covered "alpha",
        # so the notes must resume after v0.7.6 and repeat nothing.
        self.assertIn("Base tag: `v0.7.6`", text)
        self.assertIn("beta", text)
        self.assertNotIn(" alpha", text)

    def test_lightweight_tag_uses_commit_date_not_tag_creation_date(self):
        self.seed_release()
        self.repo.tag("canary-20261005-0400", date="2026-02-01T12:00:00+00:00")
        commit_date = int(self.repo.git("show", "-s", "--format=%ct", "HEAD"))
        self.assertEqual(
            canary_release.tags_with_create_dates(self.repo.path, canary_release.CANARY_GLOB),
            [(commit_date, "canary-20261005-0400")],
        )

    def test_canary_after_annotated_release_becomes_notes_base(self):
        self.repo.commit("released", date="2026-01-01T12:00:00+00:00")
        self.repo.annotated_tag("v0.7.5", date="2026-01-02T12:00:00+00:00")
        self.repo.commit("previous canary", date="2026-01-03T12:00:00+00:00")
        self.repo.tag("canary-20261004-0400")
        self.repo.commit("new feature", date="2026-01-04T12:00:00+00:00")
        text = canary_release.notes(self.repo.path)
        self.assertIn("Base tag: `canary-20261004-0400`", text)
        self.assertIn("new feature", text)
        self.assertNotIn("previous canary", text)
        self.assertNotIn("released", text)

    def test_diverged_tag_neither_skips_nor_becomes_notes_base(self):
        self.seed_release()
        self.repo.git("checkout", "-b", "other")
        self.repo.commit("other branch", date="2026-01-05T12:00:00+00:00")
        self.repo.annotated_tag("canary-20261005-0400", date="2026-01-06T12:00:00+00:00")
        self.repo.git("checkout", "main")
        self.repo.commit("main feature", date="2026-01-02T12:00:00+00:00")
        self.assertEqual(canary_release.check(self.repo.path, False)["should_skip"], "false")
        text = canary_release.notes(self.repo.path)
        self.assertIn("Base tag: `v0.7.5`", text)
        self.assertIn("main feature", text)
        self.assertNotIn("other branch", text)

    def test_head_before_released_commit_skips(self):
        self.seed_release()
        old_head = self.repo.git("rev-parse", "HEAD")
        self.repo.commit("already canaried", date="2026-01-02T12:00:00+00:00")
        self.repo.tag("canary-20261005-0400")
        self.repo.git("checkout", "--detach", old_head)
        result = canary_release.check(self.repo.path, False)
        self.assertEqual(result["should_skip"], "true")
        self.assertIn("canary-20261005-0400", result["skip_reason"])

    def test_notes_list_commits_since_previous_tag(self):
        self.seed_release()
        self.repo.commit("feature one", date="2026-10-18T11:55:08+00:00")
        self.repo.commit("feature two", date="2026-10-18T11:55:08+00:00")
        text = canary_release.notes(str(self.repo.path))
        self.assertIn("Base tag: `v0.7.5`", text)
        self.assertIn("### Changes since v0.7.5", text)
        self.assertIn("feature one", text)
        self.assertIn("feature two", text)
        self.assertNotRegex(text, r"(?m)^- [0-9a-f]+ c1$")

    def test_notes_skip_commits_that_only_touch_docs(self):
        self.seed_release()
        change = self.repo.change
        change("readme only", "README.md")
        change("site only", "website/src/content/docs/a.md", "docs/b.md")
        change("bundled prompt", "Sources/Prompts/prompt.md")
        change("code and docs", "README.md", "Sources/a.swift")
        change("unicode docs", "docs/\u00fcber.md")
        change("add moved", "Sources/moved.swift")
        self.repo.git("mv", "Sources/moved.swift", "docs/moved.swift")
        self.repo.commit("move code into docs")
        for branch, message, path in (("side", "side docs", "CONTRIBUTING.md"), ("side-code", "side code", "Sources/b.swift")):
            self.repo.git("switch", "-q", "-c", branch)
            change(message, path)
            self.repo.git("switch", "-q", "main")
            self.repo.git("merge", "-q", "--no-ff", "-m", f"merge {message}", branch)
        text = canary_release.notes(self.repo.path)
        for kept in ("bundled prompt", "code and docs", "move code into docs", "side code", "merge side code"):
            self.assertRegex(text, rf"(?m)^- [0-9a-f]+ {kept}$")
        for skipped in ("readme only", "site only", "unicode docs", "side docs", "merge side docs"):
            self.assertNotRegex(text, rf"(?m)^- [0-9a-f]+ {skipped}$")

    def test_ci_candidates_walk_back_over_docs_only_commits_to_the_app_commit(self):
        self.repo.change("code", "Sources/a.swift")
        code = self.repo.git("rev-parse", "HEAD")
        self.repo.commit("empty")
        self.repo.change("site", "website/a.md")
        self.repo.git("switch", "-q", "-c", "side")
        self.repo.change("readme", "README.md")
        self.repo.git("switch", "-q", "main")
        self.repo.git("merge", "-q", "--no-ff", "-m", "merge readme", "side")
        log = self.repo.git("log", "--first-parent", "--format=%H").splitlines()
        self.assertEqual(canary_release.ci_candidates(self.repo.path, log[0]), log[:log.index(code) + 1])
        self.assertEqual(len(log[:log.index(code) + 1]), 4)
        self.repo.change("more code", "Sources/b.swift")
        head = self.repo.git("rev-parse", "HEAD")
        self.assertEqual(canary_release.ci_candidates(self.repo.path, head), [head])

    def test_notes_without_any_tag_falls_back_to_recent_commits(self):
        self.repo.commit("first")
        text = canary_release.notes(str(self.repo.path))
        self.assertNotIn("Base tag", text)
        self.assertIn("Recent changes", text)
        self.assertIn("first", text)

    def test_notes_link_canary_guide_and_latest_stable_release(self):
        self.repo.commit("first")
        text = canary_release.notes(self.repo.path)
        self.assertIn("(https://omniwm.app/guides/install/#canary-builds)", text)
        self.assertIn("(https://github.com/OmniNull/OmniWM/releases/latest)", text)

    def test_non_commit_release_tag_fails_instead_of_looking_unreachable(self):
        self.seed_release()
        blob = self.repo.git("hash-object", "-w", str(SOURCE / "Scripts/canary_release.py"))
        self.repo.git("tag", "canary-invalid", blob)
        operations = (
            ("check", lambda: canary_release.check(self.repo.path, False)),
            ("notes", lambda: canary_release.notes(self.repo.path)),
        )
        for command, operation in operations:
            with self.subTest(command=command):
                with self.assertRaisesRegex(canary_release.CanaryError, "merge-base --is-ancestor .* failed"):
                    operation()

    def test_check_error_does_not_write_a_build_decision(self):
        self.seed_release()
        output = self.repo.path / "github-output.txt"
        blob = self.repo.git("hash-object", "-w", str(SOURCE / "Scripts/canary_release.py"))
        self.repo.git("tag", "canary-invalid", blob)
        result = subprocess.run(
            ["python3", str(SOURCE / "Scripts/canary_release.py"), "check",
             "--repo", str(self.repo.path), "--github-output", str(output)],
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("merge-base --is-ancestor", result.stderr)
        self.assertFalse(output.exists())

    def test_check_writes_github_output(self):
        self.seed_release()
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / "github-output.txt"
            run(
                [
                    "python3",
                    str(SOURCE / "Scripts" / "canary_release.py"),
                    "check",
                    "--repo",
                    str(self.repo.path),
                    "--github-output",
                    str(output),
                ]
            )
            content = output.read_text()
        self.assertIn("should_skip=true", content)
        self.assertIn("skip_reason=HEAD ", content)


class CanaryCITests(unittest.TestCase):
    def setUp(self):
        self.head = "a" * 40
        self.repository = "OmniNull/OmniWM"
        self.run = {
            "id": 100,
            "run_number": 10,
            "head_sha": self.head,
            "head_branch": "main",
            "event": "push",
            "path": ".github/workflows/ci.yml",
            "status": "completed",
            "conclusion": "success",
            "html_url": "https://github.com/OmniNull/OmniWM/actions/runs/100",
        }
        self.jobs = [
            {"name": name, "status": "completed", "conclusion": "success"}
            for name in ("Verify", "Tests")
        ]
        self.runs_path = (
            f"repos/{self.repository}/actions/workflows/ci.yml/runs"
            f"?branch=main&event=push&head_sha={self.head}&per_page=100"
        )
        self.jobs_path = f"repos/{self.repository}/actions/runs/100/jobs?filter=latest&per_page=100"
        self.responses = {
            self.runs_path: [{"workflow_runs": [self.run]}],
            self.jobs_path: [{"jobs": self.jobs}],
        }
        self.addCleanup(patch.stopall)
        self.git = patch.object(canary_release, "git", return_value=self.head).start()
        patch.object(canary_release, "ci_candidates", return_value=[self.head]).start()
        self.api = patch.object(canary_release, "github_api", side_effect=lambda path: self.responses[path]).start()

    def test_uses_checked_out_head_instead_of_event_sha(self):
        with patch.dict(os.environ, {"GITHUB_SHA": "b" * 40}):
            self.assertEqual(canary_release.verify_ci("checkout", self.repository), self.run)
        self.git.assert_called_once_with("checkout", "rev-parse", "HEAD")
        self.api.assert_any_call(self.runs_path)

    def test_docs_only_head_uses_the_run_of_the_app_commit_under_it(self):
        app = "b" * 40
        app_path = self.runs_path.replace(self.head, app)
        patch.object(canary_release, "ci_candidates", return_value=[self.head, app]).start()
        self.responses[self.runs_path] = [{"workflow_runs": []}]
        self.responses[app_path] = [{"workflow_runs": [{**self.run, "head_sha": app}]}]
        self.assertEqual(canary_release.verify_ci("checkout", self.repository)["head_sha"], app)
        self.responses[self.runs_path] = [{"workflow_runs": [{**self.run, "conclusion": "failure"}]}]
        with self.assertRaisesRegex(canary_release.CanaryError, "has not succeeded"):
            canary_release.verify_ci("checkout", self.repository)

    def test_missing_ci_is_rejected(self):
        self.responses[self.runs_path] = [{"workflow_runs": []}]
        with self.assertRaisesRegex(canary_release.CanaryError, "No OmniWM CI push run"):
            canary_release.verify_ci("checkout", self.repository)

    def test_success_for_another_commit_or_trigger_is_rejected(self):
        for field, value in (
            ("head_sha", "b" * 40),
            ("head_branch", "feature"),
            ("event", "pull_request"),
            ("path", ".github/workflows/website.yml"),
            ("path", ".github/workflows/approved-ci.yml"),
        ):
            with self.subTest(field=field):
                original = self.run[field]
                self.run[field] = value
                with self.assertRaisesRegex(canary_release.CanaryError, "does not match"):
                    canary_release.verify_ci("checkout", self.repository)
                self.run[field] = original

    def test_latest_failed_or_unfinished_run_blocks_an_older_success(self):
        older = {**self.run, "id": 99, "run_number": 9}
        self.responses[self.runs_path] = [{"workflow_runs": [older]}, {"workflow_runs": [self.run]}]
        for status, conclusion in (
            ("queued", None),
            ("in_progress", None),
            ("completed", "failure"),
            ("completed", "cancelled"),
            ("completed", "skipped"),
        ):
            with self.subTest(status=status, conclusion=conclusion):
                self.run.update(status=status, conclusion=conclusion)
                with self.assertRaisesRegex(canary_release.CanaryError, "has not succeeded"):
                    canary_release.verify_ci("checkout", self.repository)

    def test_latest_success_is_selected_across_run_pages(self):
        older = {**self.run, "id": 99, "run_number": 9, "conclusion": "failure"}
        self.responses[self.runs_path] = [{"workflow_runs": [self.run]}, {"workflow_runs": [older]}]
        self.assertEqual(canary_release.verify_ci("checkout", self.repository), self.run)

    def test_wait_watches_the_selected_run_then_verifies_its_completed_jobs(self):
        for status in ("queued", "pending", "in_progress", "waiting", "requested"):
            with self.subTest(status=status):
                self.api.reset_mock()
                self.responses[self.runs_path] = [{"workflow_runs": [{**self.run, "status": status, "conclusion": None}]}]

                def complete(command, **kwargs):
                    self.responses[self.runs_path] = [{"workflow_runs": [self.run]}]
                    return subprocess.CompletedProcess(command, 0)

                with patch.object(canary_release.subprocess, "run", side_effect=complete) as watch:
                    self.assertEqual(canary_release.verify_ci("checkout", self.repository, wait=True), self.run)
                watch.assert_called_once()
                self.assertEqual(watch.call_args.args[0], [
                    "gh", "run", "watch", str(self.run["id"]), "--repo", self.repository,
                    "--exit-status", "--interval", str(canary_release.CI_WATCH_INTERVAL_SECONDS),
                ])
                self.assertEqual([call.args[0] for call in self.api.call_args_list],
                                 [self.runs_path, self.runs_path, self.jobs_path])

    def test_completed_ci_never_starts_a_watch(self):
        with patch.object(canary_release.subprocess, "run") as watch:
            self.assertEqual(canary_release.verify_ci("checkout", self.repository, wait=True), self.run)
            for result in ("cancelled", "failure", "skipped"):
                self.run["conclusion"] = result
                with self.assertRaisesRegex(canary_release.CanaryError, "has not succeeded"):
                    canary_release.verify_ci("checkout", self.repository, wait=True)
            watch.assert_not_called()

    def test_watch_failure_blocks_even_if_the_refreshed_run_passed(self):
        pending = {**self.run, "status": "in_progress", "conclusion": None}
        self.api.side_effect = [[{"workflow_runs": [pending]}], self.responses[self.runs_path]]
        with patch.object(canary_release.subprocess, "run", return_value=subprocess.CompletedProcess([], 1)):
            with self.assertRaisesRegex(canary_release.CanaryError, "CI watch failed"):
                canary_release.verify_ci("checkout", self.repository, wait=True)

    def test_watch_success_cannot_override_the_latest_run_or_missing_jobs(self):
        pending = {**self.run, "status": "in_progress", "conclusion": None}
        for latest, reason in (
            (pending, "has not succeeded"),
            ({**self.run, "conclusion": "cancelled"}, "has not succeeded"),
            ({**self.run, "head_sha": "b" * 40}, "does not match"),
            (self.run, "Tests must complete"),
        ):
            with self.subTest(latest=latest):
                self.api.side_effect = [
                    [{"workflow_runs": [pending]}], [{"workflow_runs": [latest]}],
                    [{"jobs": [job for job in self.jobs if job["name"] != "Tests"]}],
                ]
                with patch.object(canary_release.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)):
                    with self.assertRaisesRegex(canary_release.CanaryError, reason):
                        canary_release.verify_ci("checkout", self.repository, wait=True)

    def test_required_jobs_must_complete_successfully(self):
        for name in ("Verify", "Tests"):
            for status, conclusion in (("in_progress", None), ("completed", "failure"), ("completed", "skipped")):
                with self.subTest(name=name, status=status, conclusion=conclusion):
                    self.responses[self.jobs_path] = [{"jobs": [
                        {**job, "status": status, "conclusion": conclusion} if job["name"] == name else job
                        for job in self.jobs
                    ]}]
                    with self.assertRaisesRegex(canary_release.CanaryError, name):
                        canary_release.verify_ci("checkout", self.repository)

    def test_failing_duplicate_required_job_is_rejected(self):
        self.responses[self.jobs_path] = [{"jobs": self.jobs + [
            {"name": "Tests", "status": "completed", "conclusion": "failure"},
        ]}]
        with self.assertRaisesRegex(canary_release.CanaryError, "Tests"):
            canary_release.verify_ci("checkout", self.repository)

    def test_missing_required_job_is_rejected(self):
        for name in ("Verify", "Tests"):
            with self.subTest(name=name):
                self.responses[self.jobs_path] = [{"jobs": [job for job in self.jobs if job["name"] != name]}]
                with self.assertRaisesRegex(canary_release.CanaryError, name):
                    canary_release.verify_ci("checkout", self.repository)

    def test_required_jobs_on_later_pages_are_checked(self):
        self.responses[self.jobs_path] = [{"jobs": [self.jobs[0]]}, {"jobs": [self.jobs[1]]}]
        self.assertEqual(canary_release.verify_ci("checkout", self.repository), self.run)

    def test_verify_ci_cli_reports_failure(self):
        self.run["conclusion"] = "failure"
        with patch.dict(os.environ, {"GITHUB_REPOSITORY": self.repository}), patch("sys.stderr", new_callable=io.StringIO) as errors:
            self.assertEqual(canary_release.main(["verify-ci", "--repo", "checkout"]), 2)
        self.assertIn("has not succeeded", errors.getvalue())


class CanaryWorkflowTests(unittest.TestCase):
    def step(self, name):
        workflow = (SOURCE / ".github/workflows/canary.yml").read_text()
        for step in re.split(r"^      - ", workflow, flags=re.MULTILINE):
            if step.startswith(f"name: {name}\n"):
                return step
        self.fail(f"Missing canary workflow step: {name}")

    def test_published_tag_matches_the_identity_given_to_packaging(self):
        step = self.step("Build, sign and notarize the canary app")
        script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "Scripts").mkdir()
            package = root / "Scripts/package-app.sh"
            package.write_text('#!/bin/bash\nprintf "%s" "$OMNIWM_CANARY_TAG" > "$TAG_CAPTURE"\n')
            package.chmod(0o755)
            output = root / "output"
            captured = root / "tag"
            subprocess.run(["bash", "-c", script], cwd=root, check=True, capture_output=True, env={
                **os.environ,
                "GITHUB_RUN_ID": "100",
                "GITHUB_RUN_ATTEMPT": "2",
                "GITHUB_OUTPUT": str(output),
                "TAG_CAPTURE": str(captured),
            })
            values = dict(line.split("=", 1) for line in output.read_text().splitlines())
            self.assertEqual(values["tag"], captured.read_text())
            self.assertEqual(values["tag"], f"canary-{values['stamp']}-100-2")
        publish = self.step("Publish the canary prerelease")
        self.assertIn("          TAG: ${{ steps.build.outputs.tag }}", publish.splitlines())
        self.assertNotIn('TAG="canary-', publish)

    def test_publish_names_the_archive_for_its_tag_and_checks_its_minimum_macos(self):
        step = self.step("Publish the canary prerelease")
        script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        tag = "canary-20261208-0400-100-2"
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            repo = GitRepo(root)
            repo.git("init", "-q", "--initial-branch=main")
            repo.git("config", "user.name", "Test")
            repo.git("config", "user.email", "test@example.com")
            repo.commit("fixture")
            (root / "Scripts").symlink_to(SOURCE / "Scripts", target_is_directory=True)
            info = root / "dist/OmniWM.app/Contents/Info.plist"
            info.parent.mkdir(parents=True)
            tools = root / "bin"
            tools.mkdir()
            ditto = tools / "ditto"
            ditto.write_text(textwrap.dedent("""\
                #!/usr/bin/env python3
                from pathlib import Path
                import sys
                import zipfile

                app = Path(sys.argv[-2])
                with zipfile.ZipFile(sys.argv[-1], "w") as archive:
                    info = app / "Contents/Info.plist"
                    archive.write(info, info.relative_to(app.parent))
                """))
            ditto.chmod(0o755)
            gh = tools / "gh"
            gh.write_text('#!/bin/bash\nprintf "%s\\n" "$@" > "$GH_CAPTURE"\nprintf "%s\\n" "https://example.com/release"\n')
            gh.chmod(0o755)
            capture = root / "gh-args"
            output = root / "output"
            env = {
                **os.environ,
                "PATH": f"{tools}{os.pathsep}{os.environ['PATH']}",
                "TAG": tag,
                "STAMP": "20261208-0400",
                "RUNNER_TEMP": str(root),
                "GH_CAPTURE": str(capture),
                "GITHUB_OUTPUT": str(output),
                "PYTHONDONTWRITEBYTECODE": "1",
            }
            info.write_bytes(plistlib.dumps({"LSMinimumSystemVersion": "26.0", "OMNIWMCanaryTag": tag}))
            rejected = subprocess.run(["bash", "-c", script], cwd=root, capture_output=True, text=True, env=env)
            self.assertNotEqual(rejected.returncode, 0)
            self.assertIn("require macOS 27", rejected.stderr)
            self.assertFalse(capture.exists())
            info.write_bytes(plistlib.dumps({"LSMinimumSystemVersion": "27.0", "OMNIWMCanaryTag": tag}))
            subprocess.run(["bash", "-c", script], cwd=root, check=True, capture_output=True, env=env)
            upload = f"dist/OmniWM-canary-{tag}-macos.zip"
            self.assertEqual(capture.read_text().splitlines()[:6], ["release", "create", tag, upload, "--target", repo.git("rev-parse", "HEAD")])
            self.assertIn(f"tag={tag}", output.read_text().splitlines())

    def test_forced_rebuild_still_requires_passing_ci(self):
        gate = self.step("Require passing CI for the checked-out commit")
        self.assertEqual(re.findall(r"^        if: (.+)$", gate, re.MULTILINE), [
            "steps.check.outputs.should_skip != 'true'",
        ])
        self.assertIn("        run: python3 Scripts/canary_release.py verify-ci", gate.splitlines())

    def test_wait_precedes_signing_and_the_mac_rechecks_the_pinned_checkout(self):
        workflow = (SOURCE / ".github/workflows/canary.yml").read_text()
        candidate, signing = workflow.split("\n  candidate:\n", 1)[1].split("\n  canary:\n", 1)
        self.assertIn("ref: main", candidate)
        self.assertIn("commit: ${{ steps.checkout.outputs.commit }}", candidate)
        self.assertNotIn("environment:", candidate)
        self.assertNotIn(": write", candidate)
        self.assertNotIn("secrets.", candidate)
        wait = self.step("Wait for CI on the checked-out commit")
        self.assertIn(wait, candidate)
        self.assertIn("if: steps.check.outputs.should_skip == 'false'", wait)
        self.assertIn("run: python3 Scripts/canary_release.py verify-ci --wait", wait)
        self.assertIn("needs: candidate", signing)
        self.assertIn("ref: ${{ needs.candidate.outputs.commit }}", signing)
        self.assertNotIn("ref: main", signing)
        self.assertLess(signing.index("*check-canary"), signing.index("verify-ci"))
        self.assertLess(signing.index("verify-ci"), signing.index("Import signing"))

    def test_summary_reports_ci_gate_failure(self):
        self.assertIn("        id: verify", self.step("Require passing CI for the checked-out commit").splitlines())
        step = self.step("Summarize")
        self.assertIn("        if: always()", step.splitlines())
        self.assertIn("          VERIFY_OUTCOME: ${{ steps.verify.outcome }}", step.splitlines())
        script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        with tempfile.TemporaryDirectory() as temporary:
            summary = Path(temporary) / "summary.md"
            subprocess.run(["bash", "-c", script], check=True, capture_output=True, text=True, env={
                **os.environ,
                "SHOULD_SKIP": "false",
                "SKIP_REASON": "",
                "VERIFY_OUTCOME": "failure",
                "PUBLISHED_TAG": "",
                "PUBLISHED_URL": "",
                "GITHUB_SERVER_URL": "https://github.com",
                "GITHUB_REPOSITORY": "OmniNull/OmniWM",
                "GITHUB_RUN_ID": "100",
                "GITHUB_STEP_SUMMARY": str(summary),
            })
            self.assertIn("Canary blocked", summary.read_text())
            self.assertIn("https://github.com/OmniNull/OmniWM/actions/runs/100", summary.read_text())


class CanaryCIAPITests(unittest.TestCase):
    def test_reads_all_api_pages(self):
        pages = [{"workflow_runs": []}, {"workflow_runs": [{"id": 100}]}]
        result = subprocess.CompletedProcess([], 0, json.dumps(pages), "")
        with patch.object(canary_release.subprocess, "run", return_value=result) as command:
            self.assertEqual(canary_release.github_api("repos/owner/repo/actions/runs"), pages)
        self.assertEqual(command.call_args.args[0], [
            "gh", "api", "--method", "GET", "--paginate", "--slurp", "repos/owner/repo/actions/runs",
        ])

    def test_api_failure_and_invalid_json_are_rejected(self):
        for code, output, errors in ((1, "", "HTTP 403"), (0, "not json", "")):
            with self.subTest(code=code), patch.object(
                canary_release.subprocess, "run", return_value=subprocess.CompletedProcess([], code, output, errors)
            ):
                with self.assertRaises(canary_release.CanaryError):
                    canary_release.github_api("repos/owner/repo/actions/runs")


if __name__ == "__main__":
    unittest.main()
