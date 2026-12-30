#!/usr/bin/env python3

import base64
import json
import os

# fallback below if path differs
from crewai.rag.embeddings.factory import build_embedder

url = os.environ["OLLAMA_API_URL"].rstrip("/")
raw_key = os.environ.get("OLLAMA_API_KEY", "")

# Decode base64 user:pass if needed, or pass Authorization header directly
try:
    decoded = base64.b64decode(raw_key).decode("utf-8")
    basic_b64 = base64.b64encode(decoded.encode("utf-8")).decode("ascii") if ":" in decoded else raw_key
except Exception:
    basic_b64 = raw_key

cfg = {
    "provider": "ollama",
    "config": {
        "model": "nomic-embed-text:latest",
        "url": url,
        "headers": {"Authorization": f"Basic {basic_b64}"},
    },
}

print(
    "Testing config:",
    json.dumps({**cfg, "config": {**cfg["config"], "headers": {"Authorization": "Basic <redacted>"}}}, indent=2),
)
embedder = build_embedder(cfg)
print("Built embedder:", type(embedder), getattr(embedder, "__dict__", {}))
vec = (
    embedder.embed_query("sample_pkg package directory context output")
    if hasattr(embedder, "embed_query")
    else embedder(["sample_pkg package directory context output"])
)
print("Embedding result type:", type(vec), "len:", len(vec) if hasattr(vec, "__len__") else "n/a")
