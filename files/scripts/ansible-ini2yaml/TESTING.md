# Testing `ansible-ini2yaml`

Run the converter tests from the `ansible-developer` repository root:

```bash
python3 -m pytest -v files/scripts/ansible-ini2yaml/tests/
```

The focused test can also be run on its own:

```bash
python3 -m pytest -v files/scripts/ansible-ini2yaml/tests/test_ini2yaml.py
```

The Python 3 test invokes `ini2yaml.py` and checks the generated inventory values directly. It needs Python 3, `pytest`, PyYAML, and `ansible-core`; it does not need the `pytest-ansible` plugin or an Ansible host.

`legacy_ini2yaml_python2.py` is retained as a legacy Python 2 test script and is intentionally not collected by normal pytest discovery. It is not supported by the repository's Python 3 test run.
