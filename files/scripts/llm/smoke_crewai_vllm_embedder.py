#!/usr/bin/env python3

import json
import os

from crewai.rag.embeddings.factory import build_embedder

base_url = (
    os.environ.get("VLLM_EMBED_URL") or os.environ.get("OPENAI_API_BASE") or "https://vllm-coder.llm-rtx.johnson.int/v1"
)
api_key = os.environ.get("VLLM_API_KEY") or os.environ.get("OPENAI_API_KEY") or ""
model_name = os.environ.get("VLLM_EMBED_MODEL") or "qwen-coder"

cfg = {
    "provider": "openai",
    "config": {
        "api_key": api_key,
        "api_base": base_url.rstrip("/"),
        "model_name": model_name,
    },
}

print(
    "Testing config:",
    json.dumps({**cfg, "config": {**cfg["config"], "api_key": "<redacted>" if api_key else "<empty>"}}, indent=2),
)
embedder = build_embedder(cfg)
print("Built embedder:", type(embedder))
vec = (
    embedder("sample_pkg package directory context output")
    if callable(embedder)
    else embedder.embed_query("sample_pkg package directory context output")
)
print("Result type:", type(vec), "len:", len(vec) if hasattr(vec, "__len__") else "n/a")
if isinstance(vec, (list, tuple)) and vec and hasattr(vec[0], "__len__"):
    print("First vector dim:", len(vec[0]))
