# Testing LLM embedding integrations

The scripts in this directory named `smoke_*.py` are manual integration checks, not pytest tests. They contact configured embedding services and require the optional `crewai` package, so they are not collected during normal pytest runs.

Run the vLLM check after configuring the endpoint and credentials:

```bash
VLLM_EMBED_URL="https://your-vllm-endpoint/v1" \
VLLM_API_KEY="your-api-key" \
VLLM_EMBED_MODEL="your-model" \
python3 files/scripts/llm/smoke_crewai_vllm_embedder.py
```

Run the Ollama check with a reachable API endpoint:

```bash
OLLAMA_API_URL="https://your-ollama-endpoint/api" \
OLLAMA_API_KEY="your-api-key" \
python3 files/scripts/llm/smoke_ollama_embedder.py
```

Install `crewai` only in an environment intended for these integrations. Keep credentials in environment variables and do not commit them.
