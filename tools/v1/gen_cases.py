#!/usr/bin/env python3
"""Generate the verified case set: known-good base documents plus single-rule mutations.

Every case states:
  expect    the verdict, and (when invalid) the rule IDs it must be rejected for
  assumes   the answers to open questions (spec/v1.8/ambiguities.md) the verdict depends on;
            alternatives are written "a|b"
  profiles  which conformance profiles it exercises (default: core)

Each invalid case breaks exactly one rule of an otherwise valid document, so a rejection
shows that this rule in particular is enforced.

Usage: python3 tools/v1/gen_cases.py   (rewrites cases/v1/generated/)
"""

import copy
import json
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "cases" / "v1" / "generated"

# ---------------------------------------------------------------- base documents



KNOWN_VERSION = re.compile(r"ATIF-v(1\.[0-8])")


def declared_version(path):
    """The ATIF version a case's document declares ("1.6"), when it is one the RFC defines.

    Adapters that don't claim that version skip the case. Documents with no, malformed or unknown
    versions get none: every adapter runs them, because rejecting them is part of the format.
    """
    p = path / "trajectory.json" if path.is_dir() else path
    try:
        doc = json.loads(p.read_text())
    except (ValueError, OSError):
        return None
    v = doc.get("schema_version") if isinstance(doc, dict) else None
    m = KNOWN_VERSION.fullmatch(v) if isinstance(v, str) else None
    return m.group(1) if m else None

def base18():
    """A valid ATIF-v1.8 trajectory exercising the common fields, with consistent metrics."""
    return {
        "schema_version": "ATIF-v1.8",
        "session_id": "run-001",
        "agent": {
            "name": "conformance-agent",
            "version": "1.0.0",
            "model_name": "model-a",
            "tool_definitions": [
                {"type": "function", "function": {"name": "search", "parameters": {"type": "object", "properties": {}}}}
            ],
            "extra": {},
        },
        "steps": [
            {"step_id": 1, "timestamp": "2025-10-11T10:30:00Z", "source": "system", "message": "You are helpful."},
            {"step_id": 2, "timestamp": "2025-10-11T10:30:01Z", "source": "user", "message": "Find the price of X."},
            {
                "step_id": 3,
                "timestamp": "2025-10-11T10:30:02.250+02:00",
                "source": "agent",
                "model_name": "model-a",
                "reasoning_effort": "medium",
                "message": "Searching.",
                "reasoning_content": "Need one lookup.",
                "tool_calls": [{"tool_call_id": "call_1", "function_name": "search", "arguments": {"q": "X"}}],
                "observation": {"results": [{"source_call_id": "call_1", "content": "X costs 3."}]},
                "metrics": {
                    "prompt_tokens": 100,
                    "completion_tokens": 3,
                    "cached_tokens": 40,
                    "cost_usd": 0.001,
                    "completion_token_ids": [11, 12, 13],
                    "logprobs": [-0.1, -0.2, -0.3],
                },
                "llm_call_count": 1,
            },
            {
                "step_id": 4,
                "source": "agent",
                "message": "X costs 3.",
                "metrics": {"prompt_tokens": 120, "completion_tokens": 4, "cached_tokens": 100},
            },
        ],
        "final_metrics": {
            "total_prompt_tokens": 220,
            "total_completion_tokens": 7,
            "total_cached_tokens": 140,
            "total_cost_usd": 0.001,
            "total_steps": 4,
        },
        "extra": {},
    }


def minimal(version="ATIF-v1.8", session=True):
    d = {
        "schema_version": version,
        "agent": {"name": "a", "version": "1"},
        "steps": [{"step_id": 1, "source": "user", "message": "hi"}],
    }
    if session:
        d["session_id"] = "run-001"
    return d


def with_subagents():
    """v1.7+: an embedded subagent resolved by trajectory_id, siblings sharing session_id."""
    d = base18()
    d["steps"][2]["observation"]["results"].append(
        {"content": "delegated", "subagent_trajectory_ref": [{"trajectory_id": "sub-1", "session_id": "run-001"}]}
    )
    sub = minimal()
    sub["trajectory_id"] = "sub-1"
    sub2 = minimal()
    sub2["trajectory_id"] = "sub-2"
    d["subagent_trajectories"] = [sub, sub2]
    return d


def image_part(path="https://example.com/x.png", media="image/png"):
    return {"type": "image", "source": {"media_type": media, "path": path}}


def audio_part(path="https://example.com/q.wav", media="audio/wav", **kw):
    return {"type": "audio", "source": {"media_type": media, "path": path, **kw}}


def multimodal18():
    d = base18()
    d["steps"][1]["message"] = [{"type": "text", "text": "What is this?"}, image_part(), audio_part(duration_sec=3.2)]
    return d


# ---------------------------------------------------------------- case table

CASES = []


def case(group, name, doc, valid, rules=(), assumes=None, profiles=("core",), notes=None, files=None, options=None):
    CASES.append(
        dict(group=group, name=name, doc=doc, valid=valid, rules=list(rules), assumes=assumes or {},
             profiles=list(profiles), notes=notes, files=files or {}, options=options)
    )


def mut(fn, base=base18):
    d = base()
    fn(d)
    return d


def setp(path, value):
    """Return a mutator that sets d[path...] = value (path elements: keys / indices)."""
    def f(d):
        cur = d
        for k in path[:-1]:
            cur = cur[k]
        cur[path[-1]] = value
    return f


def both(*fs):
    """Apply several mutators: to break one rule without breaking another as a side effect."""
    def f(d):
        for g in fs:
            g(d)
    return f


def delp(path):
    def f(d):
        cur = d
        for k in path[:-1]:
            cur = cur[k]
        del cur[path[-1]]
    return f


S3 = ["steps", 2]  # the tool-calling agent step
# -- valid documents ---------------------------------------------------------------------
case("valid", "base-v1.8", base18(), True)
case("valid", "minimal-v1.8", minimal(), True)
case("valid", "minimal-v1.0", minimal("ATIF-v1.0"), True)
case("valid", "minimal-v1.7-no-session-id", minimal("ATIF-v1.7", session=False), True,
     notes="session_id is Optional from v1.7")
case("valid", "empty-message", mut(setp(["steps", 1, "message"], "")), True)
case("valid", "null-optional-fields", mut(lambda d: d.update(notes=None, continued_trajectory_ref=None)), True,
     assumes={"AMB-013": "null-is-absent"})
case("valid", "integral-float-step-id", mut(setp(["steps", 0, "step_id"], 1.0)), True, assumes={"AMB-010": "accept"})
case("valid", "multimodal-v1.8", multimodal18(), True, profiles=["core", "multimodal", "audio"])
case("valid", "image-v1.6", mut(lambda d: d["steps"][0].__setitem__("message", [image_part()]),
                                lambda: minimal("ATIF-v1.6")), True, profiles=["core", "multimodal"])
case("valid", "audio-alias-mp3", mut(setp(["steps", 1, "message"], [audio_part(media="audio/mp3")])), True,
     assumes={"AMB-004": "aliases|aliases-normalized"}, profiles=["core", "audio"])
case("valid", "audio-uppercase-normalized", mut(setp(["steps", 1, "message"], [audio_part(media=" AUDIO/WAV ")])), True,
     assumes={"AMB-004": "aliases-normalized"}, profiles=["core", "audio"])
case("valid", "subagents-embedded", with_subagents(), True, profiles=["core", "subagents"])
case("valid", "ref-file-form", mut(lambda d: d["steps"][2]["observation"]["results"].append(
    {"subagent_trajectory_ref": [{"trajectory_path": "sub/trajectory.json"}]})), True, profiles=["core", "subagents"])
case("valid", "ref-v1.6-session-and-path", mut(lambda d: d["steps"][0].update(observation={"results": [
    {"subagent_trajectory_ref": [{"session_id": "s", "trajectory_path": "sub.json"}]}]}),
    lambda: minimal("ATIF-v1.6")), True, profiles=["core", "subagents"],
    notes="Valid in v1.6 and still valid under v1.7 rules (RFC back-compat claim; proved in lean/Atif/V1/Spec.lean)")
case("valid", "llm-call-count-zero-dispatch", mut(lambda d: (d["steps"][2].pop("metrics"), d["steps"][2].pop("reasoning_content"),
                                                             d["steps"][2].update(llm_call_count=0),
                                                             d.pop("final_metrics"))), True)
case("valid", "timestamp-offset-and-fraction", mut(setp(["steps", 0, "timestamp"], "2025-10-11T10:30:00.123456-05:30")), True,
     assumes={"AMB-009": "iso8601-extended|python-fromisoformat|java-time|unchecked"})
case("valid", "reasoning-effort-number", mut(setp(S3 + ["reasoning_effort"], 0.7)), True)
case("valid", "negative-cost", mut(setp(S3 + ["metrics", "cost_usd"], -0.5)), True,
     notes="No open question allows rejecting a negative cost (refunds, credits)")
case("valid", "same-tool-call-id-in-two-steps", mut(lambda d: d["steps"][3].update(
    tool_calls=[{"tool_call_id": "call_1", "function_name": "search", "arguments": {}}])), True,
    assumes={"AMB-003": "none|step"})
case("valid", "empty-steps", mut(setp(["steps"], []), minimal), True, assumes={"AMB-008": "accept"})
case("valid", "unknown-root-field-ignored", mut(setp(["custom"], 1)), True, assumes={"AMB-001": "ignore"})
case("valid", "agent-only-field-on-user-ignored", mut(setp(["steps", 1, "model_name"], "m")), True,
     assumes={"AMB-002": "ignore"})
case("valid", "dangling-embedded-ref-ignored", mut(lambda d: d["steps"][2]["observation"]["results"].append(
    {"subagent_trajectory_ref": [{"trajectory_id": "nope"}]})), True, assumes={"AMB-005": "ignore"},
    profiles=["core", "subagents"])
case("valid", "v1.6-without-session-id-latest-rules", minimal("ATIF-v1.6", session=False), True,
     assumes={"AMB-007": "latest"})

# -- JSON ----------------------------------------------------------------------------------
case("json", "not-json", '{"schema_version": "ATIF-v1.8", "agent": ', False, ["ATIF-JSON-001"])
case("json", "root-array", [minimal()], False, ["ATIF-JSON-001"])
case("json", "nan-literal", json.dumps(base18()).replace('"cost_usd": 0.001', '"cost_usd": NaN'), False,
     ["ATIF-JSON-001"], assumes={"AMB-017": "reject"})

# -- root ----------------------------------------------------------------------------------
case("root", "missing-schema-version", mut(delp(["schema_version"])), False, ["ATIF-ROOT-001"])
case("root", "unknown-schema-version", mut(setp(["schema_version"], "ATIF-v2.0")), False, ["ATIF-ROOT-001"])
case("root", "schema-version-number", mut(setp(["schema_version"], 1.8)), False, ["ATIF-ROOT-001"])
case("root", "v1.6-missing-session-id", minimal("ATIF-v1.6", session=False), False, ["ATIF-ROOT-002"],
     assumes={"AMB-007": "declared"})
case("root", "missing-agent", mut(delp(["agent"])), False, ["ATIF-ROOT-003"])
case("root", "agent-string", mut(setp(["agent"], "a")), False, ["ATIF-ROOT-003"])
case("root", "missing-steps", mut(delp(["steps"])), False, ["ATIF-ROOT-004"])
case("root", "steps-object", mut(setp(["steps"], {"1": {}})), False, ["ATIF-ROOT-004"])
case("root", "empty-steps", mut(setp(["steps"], []), minimal), False, ["ATIF-ROOT-006"], assumes={"AMB-008": "reject"})
case("root", "notes-number", mut(setp(["notes"], 3)), False, ["ATIF-ROOT-005"])
case("root", "extra-array", mut(setp(["extra"], [])), False, ["ATIF-ROOT-005"])
case("root", "session-id-number", mut(setp(["session_id"], 7)), False, ["ATIF-ROOT-005"])
case("schema", "unknown-root-field", mut(setp(["custom"], 1)), False, ["ATIF-SCHEMA-001"], assumes={"AMB-001": "reject"})
case("schema", "unknown-step-field", mut(setp(["steps", 1, "role"], "user")), False, ["ATIF-SCHEMA-001"],
     assumes={"AMB-001": "reject"})
case("schema", "unknown-metrics-field", mut(setp(S3 + ["metrics", "reasoning_tokens"], 2)), False, ["ATIF-SCHEMA-001"],
     assumes={"AMB-001": "reject"}, notes="Provider-specific metrics belong in metrics.extra")
case("schema", "v1.6-with-trajectory-id", mut(setp(["trajectory_id"], "t"), lambda: minimal("ATIF-v1.6")), False,
     ["ATIF-SCHEMA-002"], assumes={"AMB-001": "reject", "AMB-007": "declared"})
case("schema", "v1.5-with-content-parts", mut(setp(["steps", 0, "message"], [{"type": "text", "text": "hi"}]),
                                              lambda: minimal("ATIF-v1.5")), False, ["ATIF-SCHEMA-002"],
     assumes={"AMB-007": "declared"}, profiles=["core", "multimodal"])
case("schema", "v1.7-with-audio", mut(setp(["steps", 0, "message"], [audio_part()]), lambda: minimal("ATIF-v1.7")),
     False, ["ATIF-SCHEMA-002"], assumes={"AMB-007": "declared"}, profiles=["core", "audio"])
case("schema", "v1.6-with-llm-call-count", mut(setp(["steps", 0, "llm_call_count"], 1), lambda: minimal("ATIF-v1.6")),
     False, ["ATIF-SCHEMA-002"], assumes={"AMB-001": "reject", "AMB-007": "declared"})

# -- agent / final metrics ---------------------------------------------------------------------
case("agent", "missing-name", mut(delp(["agent", "name"])), False, ["ATIF-AGENT-001"])
case("agent", "name-number", mut(setp(["agent", "name"], 1)), False, ["ATIF-AGENT-001"])
case("agent", "missing-version", mut(delp(["agent", "version"])), False, ["ATIF-AGENT-002"])
case("agent", "version-number", mut(setp(["agent", "version"], 1.0)), False, ["ATIF-AGENT-002"])
case("agent", "tool-definitions-object", mut(setp(["agent", "tool_definitions"], {})), False, ["ATIF-AGENT-003"])
case("agent", "tool-definition-string", mut(setp(["agent", "tool_definitions"], ["search"])), False, ["ATIF-AGENT-003"])
case("final-metrics", "total-prompt-tokens-string", mut(setp(["final_metrics", "total_prompt_tokens"], "220")), False,
     ["ATIF-FM-001"])
case("final-metrics", "total-cost-string", mut(setp(["final_metrics", "total_cost_usd"], "0.001")), False, ["ATIF-FM-001"])
case("final-metrics", "total-steps-negative", mut(setp(["final_metrics", "total_steps"], -1)), False, ["ATIF-NUM-001"],
     assumes={"AMB-012": "counts-nonneg|harbor-subset"})

# -- steps ---------------------------------------------------------------------------------
case("step", "not-object", mut(setp(["steps", 1], "hi")), False, ["ATIF-STEP-001"])
case("step", "missing-step-id", mut(delp(["steps", 1, "step_id"])), False, ["ATIF-STEP-002"])
case("step", "step-id-string", mut(setp(["steps", 1, "step_id"], "2")), False, ["ATIF-STEP-002"],
     notes="A JSON string is not an Integer, whatever its content")
case("step", "step-id-fractional", mut(setp(["steps", 1, "step_id"], 2.5)), False, ["ATIF-STEP-002"])
case("step", "step-id-bool", mut(setp(["steps", 0, "step_id"], True)), False, ["ATIF-STEP-002"])
case("step", "step-ids-start-at-0", mut(lambda d: [s.update(step_id=i) for i, s in enumerate(d["steps"])]), False,
     ["ATIF-STEP-003"])
case("step", "step-ids-gap", mut(setp(["steps", 3, "step_id"], 5)), False, ["ATIF-STEP-003"])
case("step", "step-ids-duplicate", mut(setp(["steps", 3, "step_id"], 3)), False, ["ATIF-STEP-003"])
case("step", "timestamp-not-a-date", mut(setp(["steps", 0, "timestamp"], "yesterday")), False, ["ATIF-STEP-004"])
case("step", "timestamp-month-13", mut(setp(["steps", 0, "timestamp"], "2025-13-01T00:00:00Z")), False, ["ATIF-STEP-004"])
case("step", "timestamp-feb-30", mut(setp(["steps", 0, "timestamp"], "2025-02-30T00:00:00Z")), False, ["ATIF-STEP-004"])
case("step", "timestamp-number", mut(setp(["steps", 0, "timestamp"], 1760178600)), False, ["ATIF-STEP-004"])
case("step", "timestamp-space-separator", mut(setp(["steps", 0, "timestamp"], "2025-10-11 10:30:00")), False,
     ["ATIF-STEP-004"], assumes={"AMB-009": "iso8601-extended"})
case("step", "timestamp-date-only", mut(setp(["steps", 0, "timestamp"], "2025-10-11")), False, ["ATIF-STEP-004"],
     assumes={"AMB-009": "iso8601-extended"})
case("step", "source-assistant", mut(setp(["steps", 3, "source"], "assistant")), False, ["ATIF-STEP-005"])
case("step", "missing-source", mut(delp(["steps", 1, "source"])), False, ["ATIF-STEP-005"])
case("step", "missing-message", mut(delp(["steps", 1, "message"])), False, ["ATIF-STEP-006"])
case("step", "message-null", mut(setp(["steps", 1, "message"], None)), False, ["ATIF-STEP-006"],
     assumes={"AMB-013": "null-is-absent"})
case("step", "message-number", mut(setp(["steps", 1, "message"], 5)), False, ["ATIF-STEP-006"])
case("step", "model-name-on-user", mut(setp(["steps", 1, "model_name"], "m")), False, ["ATIF-STEP-007"],
     assumes={"AMB-002": "reject"})
case("step", "tool-calls-on-system", mut(setp(["steps", 0, "tool_calls"], [])), False, ["ATIF-STEP-007"],
     assumes={"AMB-002": "reject"})
case("step", "reasoning-content-number", mut(setp(S3 + ["reasoning_content"], 1)), False, ["ATIF-STEP-008"])
case("step", "reasoning-effort-bool", mut(setp(S3 + ["reasoning_effort"], True)), False, ["ATIF-STEP-008"])
case("step", "is-copied-context-string", mut(setp(["steps", 1, "is_copied_context"], "yes")), False, ["ATIF-STEP-008"])
case("step", "is-copied-context-int", mut(setp(["steps", 1, "is_copied_context"], 1)), False, ["ATIF-STEP-008"])
case("step", "llm-call-count-negative", mut(setp(S3 + ["llm_call_count"], -1)), False, ["ATIF-STEP-008"])
case("step", "llm-call-count-string", mut(setp(S3 + ["llm_call_count"], "1")), False, ["ATIF-STEP-008"])
# The observation no longer cites call_1, which would otherwise also break ATIF-OBS-003.
case("step", "tool-calls-object", mut(both(setp(S3 + ["tool_calls"], {}), delp(S3 + ["observation", "results", 0, "source_call_id"]))),
     False, ["ATIF-STEP-008"])
case("step", "observation-array", mut(setp(S3 + ["observation"], [])), False, ["ATIF-STEP-008"])
case("step", "extra-string", mut(setp(["steps", 1, "extra"], "x")), False, ["ATIF-STEP-008"])
case("step", "llm-zero-with-metrics", mut(lambda d: (d["steps"][2].pop("reasoning_content"), d["steps"][2].update(llm_call_count=0))),
     False, ["ATIF-STEP-009"])
case("step", "llm-zero-with-reasoning", mut(lambda d: (d["steps"][2].pop("metrics"), d["steps"][2].update(llm_call_count=0),
                                                        d.pop("final_metrics"))), False, ["ATIF-STEP-009"])

# -- tool calls & observations -------------------------------------------------------------
TC = S3 + ["tool_calls", 0]
OB = S3 + ["observation"]
# As above: the observation no longer cites the call, so only ATIF-TC-001 is broken.
NO_SOURCE = delp(S3 + ["observation", "results", 0, "source_call_id"])
case("tool-call", "missing-id", mut(both(delp(TC + ["tool_call_id"]), NO_SOURCE)), False, ["ATIF-TC-001"])
case("tool-call", "id-number", mut(both(setp(TC + ["tool_call_id"], 1), NO_SOURCE)), False, ["ATIF-TC-001"])
case("tool-call", "missing-function-name", mut(delp(TC + ["function_name"])), False, ["ATIF-TC-002"])
case("tool-call", "missing-arguments", mut(delp(TC + ["arguments"])), False, ["ATIF-TC-003"])
case("tool-call", "arguments-json-string", mut(setp(TC + ["arguments"], '{"q": "X"}')), False, ["ATIF-TC-003"],
     notes="Some providers send arguments as a JSON-encoded string; ATIF requires an object")
case("tool-call", "arguments-array", mut(setp(TC + ["arguments"], [])), False, ["ATIF-TC-003"])
case("tool-call", "extra-array", mut(setp(TC + ["extra"], [])), False, ["ATIF-TC-004"])
case("tool-call", "duplicate-id-in-step", mut(lambda d: d["steps"][2]["tool_calls"].append(
    {"tool_call_id": "call_1", "function_name": "search", "arguments": {}})), False, ["ATIF-TC-005"],
    assumes={"AMB-003": "step|trajectory"})
case("observation", "missing-results", mut(setp(OB, {})), False, ["ATIF-OBS-001"])
case("observation", "results-object", mut(setp(OB + ["results"], {})), False, ["ATIF-OBS-001"])
case("observation", "result-string", mut(setp(OB + ["results"], ["ok"])), False, ["ATIF-OBS-001"])
case("observation", "source-call-id-number", mut(setp(OB + ["results", 0, "source_call_id"], 1)), False, ["ATIF-OBS-002"])
case("observation", "content-number", mut(setp(OB + ["results", 0, "content"], 3)), False, ["ATIF-OBS-002"])
case("observation", "source-call-id-unknown", mut(setp(OB + ["results", 0, "source_call_id"], "call_9")), False,
     ["ATIF-OBS-003"])
case("observation", "source-call-id-other-step", mut(lambda d: d["steps"][3].update(
    observation={"results": [{"source_call_id": "call_1", "content": "late"}]})), False, ["ATIF-OBS-003"])

# -- content parts ---------------------------------------------------------------------------
M = ["steps", 1, "message"]
MM = dict(profiles=["core", "multimodal"])
case("content", "unknown-type-video", mut(setp(M, [{"type": "video", "source": {"path": "v.mp4"}}])), False,
     ["ATIF-CP-001"], **MM)
case("content", "missing-type", mut(setp(M, [{"text": "hi"}])), False, ["ATIF-CP-001"], **MM)
case("content", "text-part-missing-text", mut(setp(M, [{"type": "text"}])), False, ["ATIF-CP-002"], **MM)
case("content", "image-part-with-text", mut(setp(M, [dict(image_part(), text="caption")])), False, ["ATIF-CP-002"], **MM)
case("content", "text-part-with-source", mut(setp(M, [{"type": "text", "text": "hi", "source": image_part()["source"]}])),
     False, ["ATIF-CP-003"], **MM)
case("content", "image-part-missing-source", mut(setp(M, [{"type": "image"}])), False, ["ATIF-CP-003"], **MM)
case("content", "image-with-audio-media-type", mut(setp(M, [image_part(media="audio/wav")])), False, ["ATIF-CP-004"],
     profiles=["core", "multimodal", "audio"])
case("content", "audio-with-image-media-type", mut(setp(M, [audio_part(media="image/png")])), False, ["ATIF-CP-004"],
     profiles=["core", "multimodal", "audio"])
case("content", "image-bmp", mut(setp(M, [image_part(media="image/bmp")])), False, ["ATIF-IMG-001"], **MM)
case("content", "image-missing-path", mut(setp(M, [{"type": "image", "source": {"media_type": "image/png"}}])), False,
     ["ATIF-IMG-002"], **MM)
case("content", "observation-content-bad-part", mut(setp(OB + ["results", 0, "content"], [{"type": "text"}])), False,
     ["ATIF-CP-002"], **MM)
AU = dict(profiles=["core", "audio"])
case("audio", "unknown-media-type", mut(setp(M, [audio_part(media="audio/x-unknown")])), False, ["ATIF-AUD-001"], **AU)
case("audio", "mp3-alias-exact", mut(setp(M, [audio_part(media="audio/mp3")])), False, ["ATIF-AUD-001"],
     assumes={"AMB-004": "exact"}, **AU)
case("audio", "uppercase-media-type", mut(setp(M, [audio_part(media="AUDIO/WAV")])), False, ["ATIF-AUD-001"],
     assumes={"AMB-004": "exact|aliases"}, **AU)
case("audio", "missing-path", mut(setp(M, [{"type": "audio", "source": {"media_type": "audio/wav"}}])), False,
     ["ATIF-AUD-002"], **AU)
case("audio", "duration-string", mut(setp(M, [audio_part(duration_sec="3.2")])), False, ["ATIF-AUD-003"], **AU)
case("audio", "duration-negative", mut(setp(M, [audio_part(duration_sec=-1)])), False, ["ATIF-NUM-001"],
     assumes={"AMB-012": "counts-nonneg|harbor-subset|llm-call-count-duration"}, **AU)

# -- subagents & refs ------------------------------------------------------------------------
SA = dict(profiles=["core", "subagents"])
REF = ["steps", 2, "observation", "results", 1, "subagent_trajectory_ref", 0]
case("ref", "neither-id-nor-path", mut(setp(REF, {"extra": {}}), with_subagents), False, ["ATIF-REF-001"], **SA)
case("ref", "session-id-only-v1.8", mut(setp(REF, {"session_id": "run-001"}), with_subagents), False, ["ATIF-REF-001"],
     notes="The v1.7 breaking change: valid in v1.6, invalid since (proved: Atif.ref_breaking)", **SA)
case("ref", "v1.6-ref-missing-session-id", mut(lambda d: d["steps"][0].update(observation={"results": [
    {"subagent_trajectory_ref": [{"trajectory_path": "sub.json"}]}]}), lambda: minimal("ATIF-v1.6")), False,
    ["ATIF-REF-002"], assumes={"AMB-007": "declared"}, **SA)
# With a valid trajectory_id, so ATIF-REF-001 (at least one of id or path) holds whatever a mistyped path counts as.
case("ref", "trajectory-path-number", mut(setp(REF, {"trajectory_id": "sub-1", "trajectory_path": 5}), with_subagents), False,
     ["ATIF-REF-003"], **SA)
case("ref", "dangling-embedded-ref", mut(setp(REF, {"trajectory_id": "sub-9"}), with_subagents), False, ["ATIF-REF-004"],
     assumes={"AMB-005": "reject"}, **SA)


def nested_root_scope():
    """A ref inside an embedded subagent that names a sibling at the root: AMB-006 decides."""
    d = with_subagents()
    d["subagent_trajectories"][0]["steps"][0]["observation"] = {
        "results": [{"subagent_trajectory_ref": [{"trajectory_id": "sub-2"}]}]
    }
    return d


case("ref", "nested-ref-to-root-sibling-parent-scope", nested_root_scope(), False, ["ATIF-REF-004"],
     assumes={"AMB-005": "reject", "AMB-006": "parent"}, **SA)
case("ref", "nested-ref-to-root-sibling-root-scope", nested_root_scope(), True,
     assumes={"AMB-005": "reject", "AMB-006": "root"}, **SA)
case("subagent", "missing-trajectory-id", mut(lambda d: d["subagent_trajectories"][1].pop("trajectory_id"), with_subagents),
     False, ["ATIF-SUB-002"], **SA)
case("subagent", "duplicate-trajectory-id", mut(setp(["subagent_trajectories", 1, "trajectory_id"], "sub-1"), with_subagents),
     False, ["ATIF-SUB-003"], **SA)
case("subagent", "embedded-invalid-step-ids", mut(setp(["subagent_trajectories", 1, "steps", 0, "step_id"], 0), with_subagents),
     False, ["ATIF-STEP-003"], notes="Embedded subagents follow the same rules (ATIF-SUB-001)", **SA)
case("subagent", "embedded-not-object", mut(setp(["subagent_trajectories", 1], "sub-2"), with_subagents), False,
     ["ATIF-SUB-001"], **SA)

# -- metrics -----------------------------------------------------------------------------------
MT = S3 + ["metrics"]
case("metrics", "prompt-tokens-string", mut(setp(MT + ["prompt_tokens"], "100")), False, ["ATIF-MET-001"])
case("metrics", "prompt-tokens-fractional", mut(setp(MT + ["prompt_tokens"], 100.5)), False, ["ATIF-MET-001"])
case("metrics", "cost-string", mut(setp(MT + ["cost_usd"], "0.001")), False, ["ATIF-MET-001"])
case("metrics", "logprobs-strings", mut(setp(MT + ["logprobs"], ["-0.1", "-0.2", "-0.3"])), False, ["ATIF-MET-001"])
case("metrics", "token-ids-fractional", mut(setp(MT + ["completion_token_ids"], [11, 12.5, 13])), False, ["ATIF-MET-001"])
case("metrics", "prompt-tokens-negative", mut(setp(MT + ["prompt_tokens"], -1)), False, ["ATIF-NUM-001"],
     assumes={"AMB-012": "counts-nonneg"})

# -- filesystem profile ------------------------------------------------------------------------
FS = dict(profiles=["core", "multimodal", "filesystem"], options={"filesystem": True})
PNG = bytes.fromhex("89504e470d0a1a0a0000000d4948445200000001000000010806000000"
                    "1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082")
case("filesystem", "image-present", mut(setp(M, [image_part("images/a.png")])), True, files={"images/a.png": PNG}, **FS)
case("filesystem", "image-missing", mut(setp(M, [image_part("images/missing.png")])), False, ["ATIF-MEDIA-001"], **FS)
case("filesystem", "image-missing-in-observation", mut(setp(OB + ["results", 0, "content"], [image_part("images/gone.png")])),
     False, ["ATIF-MEDIA-001"], **FS)


def sub_with_missing_image():
    d = with_subagents()
    d["subagent_trajectories"][1]["steps"][0]["message"] = [image_part("images/sub-missing.png")]
    return d


case("filesystem", "image-missing-in-embedded-subagent", sub_with_missing_image(), False, ["ATIF-MEDIA-001"],
     notes="Embedded subagents follow the same rules as the parent (ATIF-SUB-001)",
     profiles=["core", "multimodal", "filesystem", "subagents"], options={"filesystem": True})


# ---------------------------------------------------------------- write


def main():
    if OUT.exists():
        shutil.rmtree(OUT)
    entries = []
    for c in CASES:
        cid = f"v1/{c['group']}/{c['name']}"
        if c["files"]:
            d = OUT / c["group"] / c["name"]
            d.mkdir(parents=True)
            target, rel = d / "trajectory.json", f"{c['group']}/{c['name']}"
            for name, data in c["files"].items():
                (d / name).parent.mkdir(parents=True, exist_ok=True)
                (d / name).write_bytes(data)
        else:
            (OUT / c["group"]).mkdir(parents=True, exist_ok=True)
            target, rel = OUT / c["group"] / f"{c['name']}.json", f"{c['group']}/{c['name']}.json"
        target.write_text(c["doc"] if isinstance(c["doc"], str) else json.dumps(c["doc"], indent=2) + "\n")
        e = {"id": cid, "input": rel, "status": "verified", "profiles": c["profiles"],
             "expect": {"valid": c["valid"], **({"violations": c["rules"]} if c["rules"] else {})}}
        version = declared_version(target.parent if c["files"] else target)
        if version:
            e["version"] = version
        if c["rules"]:
            e["rules"] = c["rules"]
        if c["assumes"]:
            e["assumes"] = c["assumes"]
        if c["options"]:
            e["options"] = c["options"]
        if c["notes"]:
            e["notes"] = c["notes"]
        entries.append(e)
    (OUT / "manifest.json").write_text(json.dumps({"suite": "generated", "cases": entries}, indent=2) + "\n")
    print(f"wrote {len(entries)} cases to {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
