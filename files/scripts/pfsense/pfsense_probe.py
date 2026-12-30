#!/usr/bin/env python3
"""Read-only probe for pfSense-pkg-RESTAPI (v2) endpoints and OpenAPI paths."""

from __future__ import annotations

import argparse
import os
from typing import Any

import httpx

CANDIDATE_PATHS = [
    "/api/v2/status/system",
    "/api/v2/status/interfaces",
    "/api/v2/status/gateways",
    "/api/v2/services/dns_forwarder/host_overrides",
    "/api/v2/services/dns_resolver/host_overrides",
    "/api/v2/services/haproxy/backends",
    "/api/v2/services/haproxy/frontends",
    "/api/v2/services/haproxy/settings",
]

SPEC_PATHS = [
    "/api/v2/schema/openapi",
    "/api/v2/openapi.json",
    "/api/v2/swagger.json",
]

DEFAULT_DUMP_TERMS = ("haproxy", "unbound", "dns_resolver", "dns_forwarder")
HTTP_METHODS = {"get", "put", "post", "patch", "delete", "options", "head"}


def build_headers(api_key: str | None, token: str | None) -> dict[str, str]:
    headers = {"Accept": "application/json"}
    if api_key:
        # Confirm exact header scheme in System > REST API > Documentation on your firewall.
        headers["X-API-Key"] = api_key
    elif token:
        headers["Authorization"] = f"Bearer {token}"
    return headers


def probe_json(client: httpx.Client, path: str) -> tuple[int, Any]:
    resp = client.get(path)
    try:
        body: Any = resp.json()
    except ValueError:
        body = resp.text[:300]
    return resp.status_code, body


def summarize_spec(spec: dict[str, Any]) -> tuple[int, int]:
    paths = spec.get("paths")
    if not isinstance(paths, dict):
        return 0, 0
    op_count = 0
    for methods in paths.values():
        if isinstance(methods, dict):
            op_count += sum(1 for k in methods if str(k).lower() in HTTP_METHODS)
    return len(paths), op_count


def main() -> None:
    default_api_key = os.getenv("PFSENSE_API_KEY") or os.getenv("PFSENSE_REST_API_KEY")
    parser = argparse.ArgumentParser(description="Probe pfSense REST API v2")
    parser.add_argument("--host", required=True, help="e.g. https://10.0.0.1 or https://fw.dettonville.int")
    parser.add_argument("--api-key", default=default_api_key)
    parser.add_argument("--bearer-token", default=os.getenv("PFSENSE_BEARER_TOKEN"))
    parser.add_argument("--verify-tls", action="store_true", help="Enable TLS cert verification")
    parser.add_argument("--dump-haproxy-paths", action="store_true")
    parser.add_argument(
        "--path-filter",
        default=None,
        help="Optional substring filter when dumping OpenAPI paths (defaults to haproxy/unbound/dns_*)",
    )
    args = parser.parse_args()

    headers = build_headers(args.api_key, args.bearer_token)
    with httpx.Client(
        base_url=args.host.rstrip("/"),
        headers=headers,
        verify=args.verify_tls,
        timeout=15.0,
    ) as client:
        spec: dict[str, Any] | None = None
        for spec_path in SPEC_PATHS:
            code, body = probe_json(client, spec_path)
            if code == 200 and isinstance(body, dict) and "paths" in body:
                path_count, op_count = summarize_spec(body)
                print(f"SPEC {spec_path} -> {code} (paths={path_count}, operations={op_count})")
                spec = body
                break
            print(f"SPEC {spec_path} -> {code}")

        if spec and isinstance(spec.get("paths"), dict) and (args.dump_haproxy_paths or args.path_filter):
            matched_paths = sorted(
                p
                for p in spec["paths"]
                if (
                    args.path_filter.lower() in str(p).lower()
                    if args.path_filter
                    else any(term in str(p).lower() for term in DEFAULT_DUMP_TERMS)
                )
            )
            print(f"\nMatching OpenAPI paths ({len(matched_paths)}):")
            for p in matched_paths:
                print(f"  {p}")

        print("\nEndpoint probes:")
        for path in CANDIDATE_PATHS:
            code, body = probe_json(client, path)
            summary = ""
            if isinstance(body, dict):
                data = body.get("data")
                if isinstance(data, list):
                    summary = f"data_len={len(data)}"
                elif isinstance(data, dict):
                    summary = f"data_keys={sorted(data.keys())[:6]}"
                else:
                    summary = f"keys={sorted(body.keys())[:6]}"
            print(f"  {path:48} -> {code} {summary}")


if __name__ == "__main__":
    main()
