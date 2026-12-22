# -*- coding: utf-8 -*-
"""test_gen_apo_layout — gen_apo / bootstrap_apo_slots 关键校验回归。

RV22-TLS-14：关键清单校验显式 raise（-O 下不被剥离）、ENGINE_ONLY
stale 检查、capacity/slot 排除 bool。
RV22-TLS-15：bootstrap check 重复/不连续/retired 类型校验、写模式
保留 retired 原 type。

python3 tools/tests/test_gen_apo_layout.py
"""
import importlib.util
import json
import pathlib
import tempfile
import unittest
from unittest import mock

GEN = pathlib.Path(__file__).resolve().parents[1] / "gen"


def load(name):
    spec = importlib.util.spec_from_file_location(name, GEN / (name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


ga = load("gen_apo_param_layout")
bs = load("bootstrap_apo_slots")


def manifest_file(data):
    fh = tempfile.NamedTemporaryFile(
        "w", suffix=".json", delete=False, encoding="utf-8")
    json.dump(data, fh)
    fh.close()
    return fh.name


class GenApoKeyChecks(unittest.TestCase):
    def test_require_raises_value_error(self):
        with self.assertRaises(ValueError):
            ga._require(False, "boom")
        ga._require(True, "ok")

    def test_bool_capacity_and_slot_rejected(self):
        for data in (
                {"capacity": True, "slots": []},
                {"capacity": 4, "slots": [
                    {"slot": True, "id": "a", "type": "float",
                     "state": "active"}]},
                {"capacity": 4, "slots": [
                    {"slot": 0, "id": "a", "type": "float",
                     "state": "retired"},
                    {"slot": 1, "id": "a", "type": "float",
                     "state": "active"}]},
        ):
            with mock.patch.object(ga, "MANIFEST", manifest_file(data)):
                with self.assertRaises(ValueError, msg=str(data)):
                    ga.load_manifest()

    def test_engine_only_stale_rejected(self):
        with mock.patch.object(ga, "ENGINE_ONLY_IDS", {"no.such.param"}):
            with self.assertRaises(ValueError) as cm:
                ga.parse_numeric_params()
        self.assertIn("ENGINE_ONLY_IDS", str(cm.exception))

    def test_real_manifest_and_table_pass(self):
        params, capacity, allocated = ga.parse_numeric_params()
        self.assertGreater(allocated, 0)
        self.assertLessEqual(allocated, capacity)
        self.assertEqual(len(params), capacity)


class BootstrapChecks(unittest.TestCase):
    def test_duplicate_and_gap_and_bad_retired_type(self):
        dup = {"slots": [
            {"slot": 0, "id": "a", "type": "float", "state": "active"},
            {"slot": 0, "id": "b", "type": "float", "state": "active"}]}
        _slots, err = bs.validate_manifest_slots(dup, 4)
        self.assertIn("重复", err)
        gap = {"slots": [
            {"slot": 1, "id": "a", "type": "float", "state": "active"}]}
        _slots, err = bs.validate_manifest_slots(gap, 4)
        self.assertIn("不连续", err)
        bad = {"slots": [
            {"slot": 0, "id": "a", "type": "double", "state": "retired"}]}
        _slots, err = bs.validate_manifest_slots(bad, 4)
        self.assertIn("type 非法", err)
        bool_slot = {"slots": [
            {"slot": True, "id": "a", "type": "float", "state": "active"}]}
        _slots, err = bs.validate_manifest_slots(bool_slot, 4)
        self.assertIn("slot 非法", err)

    def test_retired_type_preserved_on_rebuild(self):
        active = {0: "a.b"}
        types = [0, 0]  # 生成器对 retired 恒写 0=float
        retired = {1: {"slot": 1, "id": "old.c", "type": "int32",
                       "state": "retired"}}
        manifest = bs.build_manifest(active, types, 4, retired)
        self.assertEqual(manifest["slots"][1]["type"], "int32")


if __name__ == "__main__":
    unittest.main(verbosity=2)
