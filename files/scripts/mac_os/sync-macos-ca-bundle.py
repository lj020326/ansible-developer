#!/usr/bin/env python3
"""Export and deduplicate macOS Keychain root/intermediate CA certs into a PEM bundle."""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import subprocess
import sys
import tempfile
from datetime import UTC, datetime
from pathlib import Path

PEM_BLOCK_RE = re.compile(
    rb"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----",
    re.DOTALL,
)


def default_keychains(home: Path) -> list[Path]:
    return [
        Path("/System/Library/Keychains/SystemRootCertificates.keychain"),
        Path("/Library/Keychains/System.keychain"),
        home / "Library/Keychains/login.keychain-db",
        home / "Library/Keychains/login.keychain",
    ]


def collect_keychain_pem(keychains: list[Path]) -> bytes:
    chunks: list[bytes] = []
    for kc in keychains:
        if not kc.is_file() or not os.access(kc, os.R_OK):
            continue
        try:
            proc = subprocess.run(
                ["security", "find-certificate", "-a", "-p", str(kc)],
                capture_output=True,
                check=False,
                timeout=15,
            )
            if proc.returncode == 0 and proc.stdout:
                chunks.append(proc.stdout)
        except OSError:
            continue
    return b"\n".join(chunks)


def filter_with_cryptography(raw_pem: bytes) -> bytes | None:
    try:
        from cryptography import x509
        from cryptography.hazmat.primitives import serialization
    except ImportError:
        return None

    now = datetime.now(UTC)
    seen: set[str] = set()
    out: list[bytes] = []

    for block in PEM_BLOCK_RE.findall(raw_pem):
        try:
            cert = x509.load_pem_x509_certificate(block)
            nvb = getattr(
                cert,
                "not_valid_before_utc",
                cert.not_valid_before.replace(tzinfo=UTC),
            )
            nva = getattr(
                cert,
                "not_valid_after_utc",
                cert.not_valid_after.replace(tzinfo=UTC),
            )
            if not (nvb <= now <= nva):
                continue
            der = cert.public_bytes(serialization.Encoding.DER)
            fp = hashlib.sha256(der).hexdigest()
            if fp in seen:
                continue
            seen.add(fp)
            out.append(cert.public_bytes(serialization.Encoding.PEM).strip())
        except ValueError:
            continue

    if not out:
        return None
    return b"\n".join(out) + b"\n"


def filter_fallback_pem(raw_pem: bytes) -> bytes:
    seen: set[str] = set()
    out: list[bytes] = []
    for block in PEM_BLOCK_RE.findall(raw_pem):
        normalized = b"\n".join(line.strip() for line in block.splitlines() if line.strip())
        digest = hashlib.sha256(normalized).hexdigest()
        if digest in seen:
            continue
        seen.add(digest)
        out.append(block.strip())
    return (b"\n".join(out) + b"\n") if out else b""


def atomic_write(dst: Path, content: bytes) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".ca-bundle.", dir=str(dst.parent))
    tmp_path = Path(tmp_name)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, dst)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "-o",
        "--output",
        default=os.environ.get(
            "MACOS_CA_BUNDLE_PATH",
            str(Path.home() / ".cache/dettonville/macos-ca-bundle.pem"),
        ),
        help="Destination PEM bundle path",
    )
    parser.add_argument(
        "--max-age",
        type=int,
        default=int(os.environ.get("MACOS_CA_BUNDLE_MAX_AGE_SEC", "86400")),
        help="Maximum age in seconds before refreshing",
    )
    parser.add_argument(
        "-f",
        "--force",
        action="store_true",
        help="Force regeneration regardless of age",
    )
    args = parser.parse_args()

    if sys.platform != "darwin":
        return 0

    dst = Path(args.output).expanduser()
    if not args.force and dst.is_file() and dst.stat().st_size > 0:
        age = datetime.now(UTC).timestamp() - dst.stat().st_mtime
        if age < args.max_age:
            print(str(dst))
            return 0

    home = Path.home()
    raw_pem = collect_keychain_pem(default_keychains(home))
    bundle = filter_with_cryptography(raw_pem)
    if bundle is None:
        bundle = filter_fallback_pem(raw_pem)

    if not bundle:
        if dst.is_file() and dst.stat().st_size > 0:
            print(str(dst))
            return 0
        print("sync-macos-ca-bundle.py: no CA certificates exported", file=sys.stderr)
        return 1

    atomic_write(dst, bundle)
    print(str(dst))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
