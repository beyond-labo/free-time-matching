import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "ci_scope.sh"


class CIScopeTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.git("init", "--quiet", "--initial-branch=main")
        self.commit("README.md", "base")

    def git(self, *arguments: str) -> None:
        identity = ["-c", "user.name=test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"]
        subprocess.run(["git", *identity, *arguments], cwd=self.repo, check=True, capture_output=True)

    def commit(self, path: str, content: str) -> None:
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")
        self.git("add", "-A")
        self.git("commit", "--quiet", "-m", path)

    def merge(self, path: str, behind: bool = False) -> None:
        self.git("switch", "--quiet", "-c", "topic")
        self.commit(path, "changed")
        self.git("switch", "--quiet", "main")
        if behind:
            self.commit("docs/other.md", "main moved")
        self.git("merge", "--quiet", "--no-ff", "-m", "merge", "topic")

    def scope(self, event: str, conclusion: str = "") -> str:
        binaries = self.root / "bin"
        binaries.mkdir(exist_ok=True)
        fake = binaries / "gh"
        fake.write_text(f"#!/bin/bash\n[[ -n '{conclusion}' ]] || exit 1\necho '{conclusion}'\n", encoding="utf-8")
        fake.chmod(0o755)
        environment = {**os.environ, "PATH": f"{binaries}:{os.environ['PATH']}", "EVENT_NAME": event, "REPOSITORY": "o/r"}
        result = subprocess.run(
            ["bash", str(SCRIPT)], cwd=self.repo, env=environment, check=True, capture_output=True, text=True
        )
        return result.stdout.strip()

    def test_skips_changes_outside_ios(self) -> None:
        self.merge("docs/guide.md")
        self.assertEqual(self.scope("pull_request"), "run=false")
        self.assertEqual(self.scope("push"), "run=false")

    def test_runs_for_ios_inputs(self) -> None:
        for path in ("apps/ios/Himatch/App.swift", "scripts/ios/test.sh", ".github/workflows/ci-ios.yml"):
            with self.subTest(path=path):
                self.git("switch", "--quiet", "main")
                self.git("branch", "-D", "topic") if "topic" in self.branches() else None
                self.merge(path)
                self.assertEqual(self.scope("pull_request", "success"), "run=true")

    def branches(self) -> str:
        return subprocess.run(["git", "branch"], cwd=self.repo, check=True, capture_output=True, text=True).stdout

    def test_skips_main_only_when_the_same_tree_passed(self) -> None:
        self.merge("apps/ios/Himatch/App.swift")
        self.assertEqual(self.scope("push", "success"), "run=false")
        for conclusion in ("", "failure", "cancelled", "skipped"):
            with self.subTest(conclusion=conclusion):
                self.assertEqual(self.scope("push", conclusion), "run=true")

    def test_runs_main_when_the_pull_request_was_behind(self) -> None:
        self.merge("apps/ios/Himatch/App.swift", behind=True)
        self.assertEqual(self.scope("push", "success"), "run=true")

    def test_runs_when_the_scope_is_unknown(self) -> None:
        self.assertEqual(self.scope("push", "success"), "run=true")
        self.assertEqual(self.scope("workflow_dispatch"), "run=true")


if __name__ == "__main__":
    unittest.main()
