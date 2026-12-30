#!/usr/bin/env python3

import subprocess
import sys
from pathlib import Path

import yaml

TESTS_DIR = Path(__file__).resolve().parent
SCRIPT_PATH = TESTS_DIR.parent / "ini2yaml.py"


def test_hostvars():
    process = subprocess.run(
        [sys.executable, str(SCRIPT_PATH)],
        input=(TESTS_DIR / "inventory.ini").read_text(encoding="utf-8"),
        capture_output=True,
        check=True,
        text=True,
    )

    local_group = yaml.safe_load(process.stdout)["all"]["children"]["local"]
    assert local_group["hosts"]["localhost"] == {
        "host_boolean": True,
        "host_colon_double_quoted_string": "x::",
        "host_colon_quoted_string": "x::",
        "host_colons_unquoted_string": "x::",
        "host_double_quoted_string": "Hello, World!",
        "host_int": 42,
        "host_quoted_string": "Hello, World!",
        "host_unquoted_string": "abc",
    }
    assert local_group["vars"] == {
        "group_boolean": True,
        "group_colons_double_quoted_string": "x::",
        "group_colons_quoted_string": "x::",
        "group_colons_unquoted_string": "x::",
        "group_dict": "{a: 1, b: 2}",
        "group_double_quoted_string": "Hello, World!",
        "group_int": 42,
        "group_list": [1, 2, 3],
        "group_quoted_string": "Hello, World!",
        "group_unquoted_string": "abc",
    }
