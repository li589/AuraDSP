#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""进度小窗平台开关回归（Windows/Linux 默认，其他平台显式开启）。"""
import importlib.util
import os
import pathlib
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "progress_ui", ROOT / "tools" / "build" / "progress_ui.py")
ui = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ui)


class SpawnPolicy(unittest.TestCase):
    def test_windows_default_on(self):
        with mock.patch.object(ui.sys, "platform", "win32"), \
                mock.patch.dict(os.environ, {}, clear=True):
            self.assertTrue(ui._should_spawn())

    def test_linux_desktop_default_on(self):
        with mock.patch.object(ui.sys, "platform", "linux"), \
                mock.patch.dict(os.environ, {"DISPLAY": ":0"}, clear=True):
            self.assertTrue(ui._should_spawn())
        with mock.patch.object(ui.sys, "platform", "linux"), \
                mock.patch.dict(os.environ, {"WAYLAND_DISPLAY": "wayland-0"},
                                clear=True):
            self.assertTrue(ui._should_spawn())

    def test_linux_headless_skips_unless_forced(self):
        with mock.patch.object(ui.sys, "platform", "linux"), \
                mock.patch.dict(os.environ, {}, clear=True):
            self.assertFalse(ui._should_spawn())
        with mock.patch.object(ui.sys, "platform", "linux"), \
                mock.patch.dict(os.environ, {"AURADSP_PROGRESS_UI": "1"},
                                clear=True):
            self.assertTrue(ui._should_spawn())

    def test_disable_and_nested(self):
        with mock.patch.object(ui.sys, "platform", "win32"), \
                mock.patch.dict(os.environ, {"AURADSP_NO_UI": "1"},
                                clear=True):
            self.assertFalse(ui._should_spawn())
        with mock.patch.object(ui.sys, "platform", "win32"), \
                mock.patch.dict(os.environ, {"AURADSP_UI_NESTED": "1"},
                                clear=True):
            self.assertFalse(ui._should_spawn())


if __name__ == "__main__":
    unittest.main()
