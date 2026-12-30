#!/usr/bin/env python3
"""CLI probe for CrewAI event bus scope stack and memory_save_failed lifecycle."""

from __future__ import annotations

import argparse
import inspect
import tempfile
from pathlib import Path
from typing import Any

from crewai import Agent, Crew, Process, Task
from crewai.events.event_bus import crewai_event_bus


def inspect_event_bus() -> None:
    print("=== CrewAIEventsBus Inspection ===")
    print("Type:", type(crewai_event_bus))
    attrs = {
        k: repr(getattr(crewai_event_bus, k))
        for k in dir(crewai_event_bus)
        if not k.startswith("__") and ("scope" in k or "stack" in k or "event" in k)
    }
    for k, v in sorted(attrs.items()):
        print(f"  {k}: {v}")

    for method_name in ("emit", "_emit", "scoped_emit", "push_scope", "pop_scope"):
        if hasattr(crewai_event_bus, method_name):
            fn = getattr(crewai_event_bus, method_name)
            try:
                sig = inspect.signature(fn)
            except (ValueError, TypeError):
                sig = "<unavailable>"
            print(f"  method {method_name}{sig}")


def attach_trace_listeners(recorded: list[tuple[str, str, Any]]) -> None:
    """Subscribe broadly to observe event names and scope stack state around events."""
    # Inspect how crewai_event_bus registers handlers in this CrewAI version
    on_fn = getattr(crewai_event_bus, "on", None)
    if not callable(on_fn):
        print("No .on() method on crewai_event_bus; skipping listener attach.")
        return

    # Try importing memory/task events if present
    candidate_event_classes: list[type] = []
    for mod_path in (
        "crewai.events.types.memory_events",
        "crewai.events.memory_events",
        "crewai.events.types.task_events",
    ):
        try:
            mod = __import__(mod_path, fromlist=["*"])
            for _, obj in inspect.getmembers(mod, inspect.isclass):
                if "Memory" in obj.__name__ or "Task" in obj.__name__:
                    candidate_event_classes.append(obj)
        except ImportError:
            continue

    print(f"Found {len(candidate_event_classes)} candidate event classes.")
    for ev_cls in candidate_event_classes:
        try:

            @crewai_event_bus.on(ev_cls)
            def _handler(source: Any, event: Any, _cls: type = ev_cls) -> None:
                stack = getattr(crewai_event_bus, "_scope_stack", None)
                stack_len = len(stack) if hasattr(stack, "__len__") else None
                ev_type = getattr(event, "type", None) or type(event).__name__
                recorded.append((_cls.__name__, str(ev_type), stack_len))
        except Exception as exc:
            print(f"  Could not bind handler for {ev_cls.__name__}: {exc}")


def run_probe(live_llm: bool, storage_dir: Path) -> None:
    recorded: list[tuple[str, str, Any]] = []
    attach_trace_listeners(recorded)

    if not live_llm:
        print("Dry mode (--no-live): inspecting event bus & Memory construction only.")
        try:
            from crewai import Memory

            print("Memory.__init__ signature:", inspect.signature(Memory.__init__))
            for name, member in inspect.getmembers(Memory):
                if "save" in name.lower() or "scope" in name.lower() or "event" in name.lower():
                    print(f"  Memory.{name}: {member}")
        except Exception as exc:
            print(f"Memory inspection error: {exc}")
        return

    from crewai_doc_agent.config import Settings
    from crewai_doc_agent.crew import _build_crew_memory, _ensure_memory_storage
    from crewai_doc_agent.llm_client import LLMClient

    storage_root = _ensure_memory_storage()
    settings = Settings()
    client = LLMClient(config=settings)
    llm = client.get_llm()
    mem_llm = client.get_memory_llm()
    embedder = client.get_embedder_config()

    mem = _build_crew_memory(
        crew_name="probe_crew",
        memory_llm=mem_llm,
        embedder=embedder,
        storage_root=storage_root,
        scope_suffix=None,
    )

    agent = Agent(
        role="Probe Analyst",
        goal="Return a short factual summary.",
        backstory="Concise diagnostic agent.",
        llm=llm,
        memory=mem,
        verbose=True,
    )
    task = Task(
        description="Reply with a single word: pong",
        expected_output="pong",
        agent=agent,
    )
    crew = Crew(
        agents=[agent],
        tasks=[task],
        process=Process.sequential,
        memory=mem,
        embedder=embedder,
        verbose=True,
    )
    out = crew.kickoff()
    print("Crew kickoff output:", getattr(out, "raw", out))
    print("Recorded memory/task events:", recorded)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true", help="Run a minimal live Crew kickoff.")
    parser.add_argument(
        "--storage-dir",
        type=Path,
        default=Path(tempfile.mkdtemp(prefix="crewai-probe-")),
    )
    args = parser.parse_args()
    inspect_event_bus()
    run_probe(live_llm=args.live, storage_dir=args.storage_dir)


if __name__ == "__main__":
    main()
