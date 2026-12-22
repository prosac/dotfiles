"""op-env-mount: argument parsing, and when it refuses to mount. The app is never contacted."""

import importlib.machinery
import importlib.util
import os
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "dot_local/bin/executable_op-env-mount"
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("op_env_mount", str(SCRIPT))
oem = importlib.util.module_from_spec(importlib.util.spec_from_loader("op_env_mount", loader))
loader.exec_module(oem)

ENVIRONMENTS = [{"environmentId": "1", "name": "app"}, {"environmentId": "2", "name": "twin"},
                {"environmentId": "3", "name": "twin"}]


class FakeServer:
    def __init__(self, listed=(), creates=True):
        self.listed, self.creates, self.calls = listed, creates, []

    def tool(self, name, arguments, seconds=15):
        self.calls.append(name)
        if name == "list_local_env_files":
            return {"localEnvFiles": [{"mountPath": p} for p in self.listed]}
        if self.creates:
            os.mkfifo(arguments["mountPath"])
        return "ok"


class ParseTargets(unittest.TestCase):
    def test_expands_home_and_relative_paths(self):
        self.assertEqual(oem.parse_targets(["a=~/x/.env", "b=.env"]),
                         {"a": os.path.expanduser("~/x/.env"), "b": os.path.abspath(".env")})

    def test_rejects_malformed_and_repeated_arguments(self):
        for args in (["a"], ["a="], ["=/x"], ["a=/x", "a=/y"]):
            with self.subTest(args), self.assertRaises(oem.MountError):
                oem.parse_targets(args)


class Mount(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = os.path.join(tmp.name, ".env")

    def mount(self, server, name="app", path=None):
        return oem.mount(server, "acc", ENVIRONMENTS, name, path or self.path)

    def test_creates_a_mount(self):
        self.assertEqual(self.mount(FakeServer()), "mounted")

    def test_an_existing_mount_is_left_as_it_is(self):
        os.mkfifo(self.path)
        server = FakeServer(listed=[self.path])
        self.assertEqual(self.mount(server), "already mounted")
        self.assertNotIn("create_local_env_file", server.calls)

    def test_never_creates_over_an_existing_file(self):
        Path(self.path).write_text("KEEP=1")
        server = FakeServer()
        with self.assertRaises(oem.MountError):
            self.mount(server)
        self.assertNotIn("create_local_env_file", server.calls)
        self.assertEqual(Path(self.path).read_text(), "KEEP=1")

    def test_refuses_unknown_and_ambiguous_names(self):
        for name in ("missing", "twin"):
            server = FakeServer()
            with self.subTest(name), self.assertRaises(oem.MountError):
                self.mount(server, name)
            self.assertEqual(server.calls, [])

    def test_refuses_a_missing_directory(self):
        with self.assertRaises(oem.MountError):
            self.mount(FakeServer(), path=self.path + "/nope/.env")


if __name__ == "__main__":
    unittest.main()
