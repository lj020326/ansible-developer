import importlib.util
from pathlib import Path

import pytest


SCRIPT_PATH = Path(__file__).resolve().parents[2] / "sync-records-bidirectional.py"
SPEC = importlib.util.spec_from_file_location("sync_records_bidirectional", SCRIPT_PATH)
sync_records = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(sync_records)


def make_config(tmp_path: Path) -> dict:
    local_dir = tmp_path / "local"
    remote_dir = tmp_path / "remote"
    local_dir.mkdir()
    remote_dir.mkdir()
    return {
        "local_dir": local_dir,
        "remote_dir": remote_dir,
        "smb_url": "//example/share",
        "mount_point": tmp_path / "mount",
        "hash_db": tmp_path / "hashes.yml",
        "log_file": tmp_path / "sync.log",
        "ignore_patterns": ["*.tmp"],
        "exclude_remote_update": [],
    }


class TestConfiguration:
    def test_load_yaml_config_applies_defaults_and_expands_paths(self, tmp_path):
        config_path = tmp_path / "config.yml"
        config_path.write_text(
            "local_dir: /tmp/local\n"
            "remote_dir: /tmp/remote\n"
            "smb_url: //example/share\n"
            "mount_point: /tmp/mount\n",
            encoding="utf-8",
        )

        config = sync_records.load_yaml_config(config_path)

        assert config["local_dir"] == Path("/tmp/local")
        assert config["remote_dir"] == Path("/tmp/remote")
        assert config["hash_db"] == Path.home() / ".sync-data/sync-hash-data.yml"
        assert config["ignore_patterns"] == [".DS_Store", "*.tmp", "Thumbs.db", "._*"]
        assert config["exclude_remote_update"] == []

    def test_load_yaml_config_exits_when_required_fields_are_missing(self, tmp_path, capsys):
        config_path = tmp_path / "config.yml"
        config_path.write_text("local_dir: /tmp/local\n", encoding="utf-8")

        with pytest.raises(SystemExit) as exc_info:
            sync_records.load_yaml_config(config_path)

        assert exc_info.value.code == 1
        assert "Missing required keys" in capsys.readouterr().err


class TestPatternMatching:
    def test_ignore_patterns_match_names_and_nested_relative_paths(self):
        patterns = ["*.tmp", "._*"]
        spec = sync_records.build_pattern_spec(patterns)

        assert sync_records.should_skip_file("draft.tmp", patterns, spec)
        assert sync_records.should_skip_file("nested/draft.tmp", patterns, spec)
        assert sync_records.should_skip_file("nested/._metadata", patterns, spec)
        assert not sync_records.should_skip_file("nested/notes.txt", patterns, spec)

    def test_build_pattern_spec_does_not_suppress_unexpected_errors(self, monkeypatch):
        class BrokenPathSpec:
            @staticmethod
            def from_lines(*args):
                raise RuntimeError("unexpected failure")

        monkeypatch.setattr(sync_records, "HAS_PATHSPEC", True)
        monkeypatch.setattr(sync_records, "pathspec", type("PathSpecModule", (), {"PathSpec": BrokenPathSpec}))

        with pytest.raises(RuntimeError, match="unexpected failure"):
            sync_records.build_pattern_spec(["*.tmp"])

    def test_build_pattern_spec_falls_back_for_invalid_patterns(self, monkeypatch):
        class InvalidPathSpec:
            @staticmethod
            def from_lines(*args):
                raise ValueError("invalid pattern")

        monkeypatch.setattr(sync_records, "HAS_PATHSPEC", True)
        monkeypatch.setattr(sync_records, "pathspec", type("PathSpecModule", (), {"PathSpec": InvalidPathSpec}))

        assert sync_records.build_pattern_spec(["*.tmp"]) is None


class TestFileMetadata:
    def test_compute_file_info_reuses_cached_hash_unless_forced(self, tmp_path):
        source = tmp_path / "record.txt"
        source.write_text("record contents", encoding="utf-8")
        actual_info = sync_records.compute_file_info(source)
        cached_info = {**actual_info, "hash": "cached-hash"}

        assert sync_records.compute_file_info(source, cached_info) is cached_info
        forced_info = sync_records.compute_file_info(source, cached_info, force_rehash=True)
        assert forced_info["hash"] == actual_info["hash"]
        assert forced_info["size"] == len("record contents")

    def test_scan_directory_skips_ignored_files(self, tmp_path):
        (tmp_path / "keep.txt").write_text("keep", encoding="utf-8")
        (tmp_path / "skip.tmp").write_text("skip", encoding="utf-8")

        files = sync_records.scan_directory(
            tmp_path, {}, False, "Local", ["*.tmp"], sync_records.build_pattern_spec(["*.tmp"])
        )

        assert set(files) == {"keep.txt"}


class TestBidirectionalSync:
    def test_sync_copies_changes_honors_patterns_and_saves_local_hashes(
        self, tmp_path, monkeypatch
    ):
        config = make_config(tmp_path)
        local_dir = config["local_dir"]
        remote_dir = config["remote_dir"]
        (local_dir / "local-only/nested.txt").parent.mkdir(parents=True)
        (local_dir / "local-only/nested.txt").write_text("local", encoding="utf-8")
        (local_dir / "shared.txt").write_text("local version", encoding="utf-8")
        (local_dir / "protected.txt").write_text("local version", encoding="utf-8")
        (local_dir / "ignored.tmp").write_text("ignored", encoding="utf-8")
        (remote_dir / "remote-only.txt").write_text("remote", encoding="utf-8")
        (remote_dir / "shared.txt").write_text("remote version", encoding="utf-8")
        (remote_dir / "protected.txt").write_text("remote version", encoding="utf-8")
        config["exclude_remote_update"] = ["protected.txt"]
        monkeypatch.setattr(sync_records, "send_notifications", lambda *args, **kwargs: None)

        sync_records.bidirectional_sync(config)

        assert (remote_dir / "local-only/nested.txt").read_text(encoding="utf-8") == "local"
        assert (remote_dir / "shared.txt").read_text(encoding="utf-8") == "local version"
        assert (local_dir / "remote-only.txt").read_text(encoding="utf-8") == "remote"
        assert (remote_dir / "protected.txt").read_text(encoding="utf-8") == "remote version"
        assert not (remote_dir / "ignored.tmp").exists()
        hash_db = sync_records.load_hash_db(config["hash_db"])
        assert set(hash_db) == {"local-only/nested.txt", "shared.txt", "protected.txt"}

    def test_dry_run_does_not_copy_files(self, tmp_path, monkeypatch):
        config = make_config(tmp_path)
        (config["local_dir"] / "new.txt").write_text("new", encoding="utf-8")
        monkeypatch.setattr(sync_records, "send_notifications", lambda *args, **kwargs: None)

        sync_records.bidirectional_sync(config, dry_run=True)

        assert not (config["remote_dir"] / "new.txt").exists()
        assert config["hash_db"].exists()
