#!/usr/bin/env python3
"""Tests for `sys-outdated`: the parsers, fed output captured from the real tools.

The channels themselves call dnf, flatpak, mise and friends and are not run here. Stdlib only.

Run: python3 tests/test_sys_outdated.py   (or `mise run ch:test`)
"""

from __future__ import annotations

import importlib.util
import sys
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parent.parent / "dot_local" / "bin" / "executable_sys-outdated"


def load_tool():
    spec = importlib.util.spec_from_loader("sys_outdated_tool", loader=None)
    module = importlib.util.module_from_spec(spec)
    # Register before exec: @dataclass looks its module up in sys.modules.
    sys.modules["sys_outdated_tool"] = module
    exec(compile(TOOL.read_text(), str(TOOL), "exec"), module.__dict__)  # noqa: S102
    return module


tool = load_tool()


class DnfPending(unittest.TestCase):
    def test_package_rows_are_counted(self):
        out = "glaze-devel.aarch64  7.0.2-1.fc43  updates\nglaze-devel.x86_64   7.0.2-1.fc43  updates\n"
        self.assertEqual(tool.dnf_pending(out), ["glaze-devel.aarch64", "glaze-devel.x86_64"])

    def test_headers_and_obsoletes_are_not_packages(self):
        out = "Obsoleting packages\n kernel.x86_64  7.3.4-100.fc43  updates\n\nfoo.noarch 1-1 updates\n"
        self.assertEqual(tool.dnf_pending(out), ["foo.noarch"])

    def test_no_output_is_nothing_pending(self):
        self.assertEqual(tool.dnf_pending(""), [])


class NewestKernel(unittest.TestCase):
    def test_the_first_row_is_the_newest(self):
        out = (
            "kernel-core-7.3.4-100.fc43.x86_64             Wed 18 Nov 2026 01:42:01 PM CET\n"
            "kernel-core-7.3.3-100.fc43.x86_64             Fri 13 Nov 2026 10:01:40 AM CET\n"
        )
        self.assertEqual(tool.newest_kernel(out), "7.3.4-100.fc43.x86_64")

    def test_no_kernel_package_is_an_empty_answer(self):
        self.assertEqual(tool.newest_kernel(""), "")


class OpenPortRanges(unittest.TestCase):
    def test_a_range_is_reported(self):
        out = "  services: dhcpv6-client samba-client ssh\n  ports: 1025-65535/udp 1025-65535/tcp\n"
        self.assertEqual(tool.open_port_ranges(out), ["1025-65535/udp", "1025-65535/tcp"])

    def test_single_ports_are_deliberate_and_left_out(self):
        self.assertEqual(tool.open_port_ranges("  ports: 8443/tcp 53/udp\n"), [])

    def test_a_zone_without_ports(self):
        self.assertEqual(tool.open_port_ranges("  ports: \n"), [])


class NonLoopback(unittest.TestCase):
    def test_loopback_listeners_are_dropped(self):
        out = (
            "LISTEN 0 128      0.0.0.0:22       0.0.0.0:*\n"
            "LISTEN 0 4096   127.0.0.1:631      0.0.0.0:*\n"
            "LISTEN 0 4096 127.0.0.53%lo:53     0.0.0.0:*\n"
            "LISTEN 0 4096       [::1]:631         [::]:*\n"
            "LISTEN 0 128         [::]:22          [::]:*\n"
        )
        self.assertEqual(tool.non_loopback(out), ["0.0.0.0:22", "[::]:22"])


class FwupdDevices(unittest.TestCase):
    def test_only_a_device_with_a_release_waiting_is_listed(self):
        out = (
            '{"Devices": [{"Name": "UEFI dbx", "Version": "20250902", "Releases": [{"Version": "20260402"}]},'
            ' {"Name": "FHD WebCam", "Version": "1.2", "Releases": []}]}'
        )
        self.assertEqual(tool.fwupd_devices(out), ["UEFI dbx 20250902 → 20260402"])

    def test_no_updates_is_an_empty_document_or_no_json_at_all(self):
        self.assertEqual(tool.fwupd_devices('{"Devices": []}'), [])
        self.assertEqual(tool.fwupd_devices("No updates available"), [])


class ImageAges(unittest.TestCase):
    NOW = 1_800_000_000

    def test_an_image_with_two_tags_counts_once(self):
        day = 86400
        out = (
            f'[{{"Id": "a", "Created": {self.NOW - 40 * day}}}, {{"Id": "a", "Created": {self.NOW - 40 * day}}},'
            f' {{"Id": "b", "Created": {self.NOW - 2 * day}}}]'
        )
        self.assertEqual(tool.image_ages(out, self.NOW), (2, 1))

    def test_output_that_is_not_json_counts_nothing(self):
        self.assertEqual(tool.image_ages("3 hours ago", self.NOW), (0, 0))


class MisePrunable(unittest.TestCase):
    def test_each_version_once(self):
        out = (
            "mise pruned configuration links [dryrun]\n"
            "mise deno@2.6.5 [dryrun]                 uninstall\n"
            "mise deno@2.6.5 [dryrun]                 remove ~/.local/share/mise/installs/deno/2.6.5\n"
            "mise deno@2.6.5 [dryrun]               ✓ done\n"
            "mise go@1.25.3 [dryrun]                  uninstall\n"
        )
        self.assertEqual(tool.mise_prunable(out), ["deno@2.6.5", "go@1.25.3"])


class Render(unittest.TestCase):
    def test_a_section_shows_its_details_and_its_fix(self):
        section = tool.Section("dnf", tool.PENDING, "2 package(s)", ["a.x86_64", "b.noarch"], "sudo dnf upgrade")
        self.assertEqual(
            tool.render([section]),
            "● dnf: 2 package(s)\n    a.x86_64\n    b.noarch\n    → sudo dnf upgrade",
        )


if __name__ == "__main__":
    unittest.main()
