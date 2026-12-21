#!/usr/bin/env python3
"""Generate the verified ATIF v2.0 cases (cases/v2/generated).

Two valid base documents, one `trajectories` and one `events`, exercise most of v2.0. Every other
case changes one thing, so that it breaks exactly one rule of spec/v2.0/rules.json (or none, for
the valid variants). A case whose verdict depends on an open question of
spec/v2.0/ambiguities.md says so in `assumes`. `atif-check-cases` checks both properties under
every interpretation.

    python3 tools/v2/gen_cases.py
"""
from __future__ import annotations

import copy
import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "cases" / "v2" / "generated"

DIGEST = "urn:sha256:" + "4a" * 32


def meta(document_type, **extra):
    m = {"schema_version": "ATIF-v2.0", "document_type": document_type, "create_time": "2026-10-30T18:00:10Z"}
    m.update(extra)
    return {"type": "meta", "meta": m}


# ---- The trajectories base ----

AGENT = {"name": "my-agent", "version": "1.0", "model": {"name": "claude-sonnet-4-5", "provider": "anthropic"}}


def trajectories_base():
    manifest = {
        "sessions": [{"type": "session", "session_id": "sess-1", "session": {"title": "Fix auth"}}],
        "trajectories": [
            {"type": "trajectory", "session_id": "sess-1", "trajectory_id": "traj-1",
             "trajectory": {"agent": {"name": "my-agent", "model": {"name": "claude-sonnet-4-5"}},
                            "status": "completed", "step_count": 3}},
        ],
    }
    return [
        meta("trajectories", manifest=manifest),
        {"type": "session", "session_id": "sess-1",
         "session": {"title": "Fix auth", "start_time": "2026-10-30T18:00:01Z", "end_time": "2026-10-30T18:00:09Z"}},
        {"type": "trajectory", "session_id": "sess-1", "trajectory_id": "traj-1", "trajectory": {
            "agent": copy.deepcopy(AGENT),
            "environments": [{"name": "main", "cwd": "/workspace", "os": "linux"},
                             {"name": "sandbox", "sandbox": {"type": "docker", "network_restricted": True}}],
            "status": "completed", "step_count": 3, "first_step_id": 1,
            "ancestor_trajectory_ids": [], "trajectory_depth": 0, "child_trajectory_ids": ["traj-1#retry-1", "sub-1"],
            "start_time": "2026-10-30T18:00:01Z", "end_time": "2026-10-30T18:00:05Z",
            "final_metrics": {"total_input_tokens": 300, "total_output_tokens": 40, "total_cache_read_tokens": 100,
                              "total_steps": 3, "total_llm_calls": 2},
            "tags": ["auth"]}},
        {"type": "step", "session_id": "sess-1", "trajectory_id": "traj-1", "step": {
            "step_id": 1, "event_ids": ["ev-1"], "source": "user",
            "start_time": "2026-10-30T18:00:01Z", "end_time": "2026-10-30T18:00:01Z",
            "content": [{"type": "text", "text": "Run the auth tests."}]}},
        {"type": "step", "session_id": "sess-1", "trajectory_id": "traj-1", "step": {
            "step_id": 2, "event_ids": ["ev-2", "ev-3"], "source": "agent",
            "start_time": "2026-10-30T18:00:02Z", "end_time": "2026-10-30T18:00:03Z",
            "model": {"name": "claude-sonnet-4-5", "reasoning_effort": "high"},
            "content": [
                {"type": "reasoning", "reasoning": {"text": "I'll run pytest."}},
                {"type": "text", "text": "Running the tests."},
                {"type": "action", "action_id": "call_1"}],
            "actions": [{
                "action_id": "call_1", "event_ids": ["ev-2", "ev-3"], "type": "tool", "name": "Bash",
                "executor": "environment", "environment_name": "main",
                "arguments": {"command": "pytest tests/test_auth.py"},
                "approval": {"decision": "approved", "authority": "policy"},
                "output": [{"type": "text", "text": "3 passed"}],
                "canonical": {"type": "shell_command",
                              "shell_command": {"command": "pytest tests/test_auth.py", "cwd": "/workspace", "exit_code": 0}},
                "start_time": "2026-10-30T18:00:02Z", "end_time": "2026-10-30T18:00:03Z"}],
            "stop_reason": "tools",
            "metrics": {"input_tokens": 150, "output_tokens": 20, "cache_read_tokens": 50, "cache_write_tokens": 10,
                        "reasoning_tokens": 5, "cost_usd": 0.002, "duration_ms": 900, "response_id": "msg_1",
                        "granular": [{"model_name": "claude-sonnet-4-5", "modality": "text", "input_tokens": 150,
                                      "output_tokens": 20}]}}},
        {"type": "step", "session_id": "sess-1", "trajectory_id": "traj-1", "step": {
            "step_id": 3, "event_ids": ["ev-6"], "source": "agent",
            "start_time": "2026-10-30T18:00:05Z", "end_time": "2026-10-30T18:00:05Z",
            "content": [
                {"type": "text", "text": "All auth tests pass."},
                {"type": "image", "source": {"media_type": "image/png", "uri": "blobs/sha256/4a/" + "4a" * 32,
                                             "digest": DIGEST, "size_bytes": 1024}},
                {"type": "data", "data": {"passed": 3}}],
            "citations": [{"uri": "file:///workspace/tests/test_auth.py", "title": "test_auth.py"}],
            "stop_reason": "completed",
            "metrics": {"input_tokens": 150, "output_tokens": 20, "cache_read_tokens": 50}}},
        {"type": "trajectory", "session_id": "sess-1", "trajectory_id": "traj-1#retry-1", "trajectory": {
            "parent_trajectory_id": "traj-1", "parent_reason": "retry", "parent_event_id": "ev-4",
            "parent_step_id": 2, "parent_steps_excluded": True, "ancestor_trajectory_ids": ["traj-1"],
            "trajectory_depth": 1, "agent": {"name": "my-agent"}, "status": "cancelled",
            "step_count": 1, "first_step_id": 3}},
        {"type": "step", "session_id": "sess-1", "trajectory_id": "traj-1#retry-1", "step": {
            "step_id": 3, "event_ids": ["ev-5"], "source": "agent", "stop_reason": "cancelled",
            "content": [{"type": "text", "text": "Let me also"}]}},
        {"type": "trajectory", "session_id": "sess-1", "trajectory_id": "sub-1", "trajectory": {
            "parent_trajectory_id": "traj-1", "parent_reason": "subagent", "parent_action_id": "call_1",
            "parent_step_id": 2, "ancestor_trajectory_ids": ["traj-1"], "trajectory_depth": 1,
            "agent": {"name": "reviewer", "role": "reviewer"}, "status": "completed", "step_count": 2,
            "first_step_id": 1}},
        {"type": "step", "session_id": "sess-1", "trajectory_id": "sub-1", "step": {
            "step_id": 1, "source": "system",
            "compaction": {"trigger": "subagent_handoff", "boundary": "append", "summary": "Review the auth change.",
                           "tokens_before": 1200, "tokens_after": 300}}},
        {"type": "step", "session_id": "sess-1", "trajectory_id": "sub-1", "step": {
            "step_id": 2, "source": "agent", "agent_name": "reviewer", "stop_reason": "completed",
            "content": [{"type": "text", "text": "Looks good."}],
            "actions": [{"action_id": "sub-call-1", "name": "Read", "executor": "client",
                         "canonical": {"type": "file_read", "file_read": {"path": "src/auth.py", "digest": DIGEST}},
                         "output": [{"type": "text", "text": "def login(): ..."}]}]}},
        {"type": "extension", "trajectory_id": "traj-1",
         "extension": {"namespace": "com.example.annotation", "data": {"label": "good"}}},
    ]


# ---- The events base ----

def ev(eid, seq, sec, tid="traj-1", **payload):
    e = {"event_id": eid, "seq": seq, "timestamp": f"2026-10-30T18:00:{sec:02d}Z"}
    e.update(payload)
    return {"type": "event", "trajectory_id": tid, "event": e}


def events_base():
    return [
        meta("events"),
        {"type": "event", "session_id": "sess-1",
         "event": {"event_id": "s-1", "seq": 1, "timestamp": "2026-10-30T18:00:00Z", "session": {"title": "Fix auth"}}},
        ev("ev-0", 2, 0, trajectory={"agent": {"name": "my-agent", "model": {"name": "claude-sonnet-4-5"}},
                                     "environments": [{"name": "main", "cwd": "/workspace"},
                                                      {"name": "sandbox", "sandbox": {"type": "docker"}}]}),
        ev("ev-1", 3, 1, step={"source": "user", "content": [{"text": "Check git status and recent commits."}]}),
        ev("ev-2", 4, 2, response_id="msg_1", step={
            "source": "agent",
            "content": [{"text": "Checking both now."}, {"action_id": "call_1"}, {"action_id": "call_2"}],
            "actions": [
                {"action_id": "call_1", "name": "Bash", "executor": "environment", "environment_name": "main",
                 "arguments": {"command": "git status -s"}, "canonical": {"shell_command": {"command": "git status -s"}}},
                {"action_id": "call_2", "name": "Bash", "arguments": {"command": "git log -n 2"},
                 "canonical": {"shell_command": {"command": "git log -n 2"}}}],
            "stop_reason": "tools",
            "metrics": {"input_tokens": 120, "output_tokens": 30, "cache_read_tokens": 100, "reasoning_tokens": 10}}),
        ev("ev-3", 5, 3, action={"action_id": "call_2", "output": [{"text": "a1b2c3d Fix auth retry"}],
                                 "canonical": {"shell_command": {"exit_code": 0}}}),
        ev("ev-4", 6, 4, action={"action_id": "call_1", "output": [{"text": "M src/auth.py"}],
                                 "canonical": {"shell_command": {"exit_code": 0}}}),
        ev("ev-5", 7, 5, response_id="msg_bad", step={"source": "agent", "content": [{"text": "Let me also"}],
                                                       "stop_reason": "cancelled"}),
        ev("ev-6", 8, 6, response_id="msg_2", branch={"after_event_id": "ev-4", "reason": "retry"},
           step={"source": "agent", "content": [{"text": "src/auth.py has uncommitted changes."}],
                 "stop_reason": "completed"}),
        ev("ev-7", 9, 7, trajectory={"status": "completed"}),
        {"type": "extension", "trajectory_id": "traj-1",
         "extension": {"namespace": "https://example.com/ext/annotation", "data": {"label": "good"}}},
    ]


# ---- Cases ----

CASES = []


def case(group, name, records=None, *, kind, rule=None, assumes=None, notes=None, text=None):
    ext = ".atif.jsonl" if kind == "trajectories" else ".atif-e.jsonl"
    rel = f"{kind}/{group}/{name}{ext}"
    if text is None:
        text = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in records)
    path = OUT / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    c = {"id": f"v2/{kind}/{group}/{name}", "input": rel, "status": "verified", "version": "2.0",
         "profiles": ["core", f"v2-{kind}"]}
    if rule:
        c["rules"] = [rule]
        c["expect"] = {"valid": False, "violations": [rule]}
    else:
        c["expect"] = {"valid": True}
    if assumes:
        c["assumes"] = assumes
    if notes:
        c["notes"] = notes
    CASES.append(c)


def T(group, name, mutate=None, rule=None, **kw):
    d = trajectories_base()
    if mutate:
        r = mutate(d)
        if isinstance(r, list):
            d = r
    case(group, name, d, kind="trajectories", rule=rule, **kw)


def E(group, name, mutate=None, rule=None, **kw):
    d = events_base()
    if mutate:
        r = mutate(d)
        if isinstance(r, list):
            d = r
    case(group, name, d, kind="events", rule=rule, **kw)


# Indexes into the trajectories base.
META, SESSION, TRAJ, S1, S2, S3, RETRY, RETRY_S3, SUB, SUB_S1, SUB_S2, EXT = range(12)
# Indexes into the events base.
E_META, E_SESSION, E_EV0, E_EV1, E_EV2, E_EV3, E_EV4, E_EV5, E_EV6, E_EV7, E_EXT = range(11)


def step(d, i):
    return d[i]["step"]


def traj(d, i=TRAJ):
    return d[i]["trajectory"]


def evp(d, i, key):
    return d[i]["event"][key]


def set_(path_fn, value):
    def m(d):
        obj, key = path_fn(d)
        obj[key] = value
    return m


def gen():
    # ---- valid ----
    T("valid", "base")
    E("valid", "base")
    T("valid", "minimal", lambda d: [meta("trajectories"),
                                      {"type": "trajectory", "trajectory_id": "t", "trajectory": {"agent": {"name": "a"}}}])
    E("valid", "minimal", lambda d: [meta("events"),
                                      ev("e1", 1, 1, step={"source": "user", "content": [{"text": "hi"}]})])
    T("valid", "meta-only", lambda d: [meta("trajectories")])
    T("valid", "interleaved-steps", lambda d: d[:S2] + [d[SUB], d[SUB_S1], d[S2]] + [d[S3], d[RETRY], d[RETRY_S3], d[SUB_S2], d[EXT]],
      notes="Readers MUST accept step records interleaved across trajectories (Record Ordering 7)")
    T("valid", "crlf-and-blank-lines", text="\r\n".join(json.dumps(r) for r in trajectories_base()) + "\r\n\r\n",
      notes="CR before LF and blank lines are not records")
    def no_sessions(d):
        d[META]["meta"].pop("manifest")
        for r in d:
            r.pop("session_id", None)
        return [r for r in d if r["type"] != "session"]
    T("valid", "no-session-records", no_sessions,
      notes="session_id is a correlating identifier; SessionRecord lines are optional (Record Envelope 3)")
    T("valid", "delta-zero-steps", lambda d: (traj(d, RETRY).update(step_count=0), traj(d, RETRY).pop("first_step_id"),
                                              d.pop(RETRY_S3)) and None,
      notes="A Delta branch with no diverged step: step_count 0, first_step_id omitted")
    T("valid", "self-contained-fork", lambda d: d.append(
        {"type": "trajectory", "trajectory_id": "fork-1", "trajectory": {
            "parent_trajectory_id": "traj-1", "parent_reason": "fork", "parent_event_id": "ev-1",
            "agent": {"name": "my-agent"}, "step_count": 2, "first_step_id": 1}}) or d.extend([
        {"type": "step", "trajectory_id": "fork-1", "step": {"step_id": 1, "source": "user",
            "original_trajectory_id": "traj-1", "original_trajectory_reason": "fork",
            "content": [{"type": "text", "text": "Run the auth tests."}]}},
        {"type": "step", "trajectory_id": "fork-1", "step": {"step_id": 2, "source": "user",
            "content": [{"type": "text", "text": "Actually, run everything."}]}}]))
    T("valid", "mcp-tool-only-canonical", lambda d: step(d, S2)["actions"][0].update(
        canonical={"type": "mcp_tool", "mcp": {"server_name": "github", "tool_name": "get_issue"}}))
    T("valid", "uri-extension-namespace", lambda d: traj(d).update(
        extensions={"https://example.com/ext": {"k": 1}, "com.harborframework.v1": {"schema_version": "ATIF-v1.8"}}))
    T("valid", "timestamp-offset-and-fraction", lambda d: step(d, S1).update(
        start_time="2026-10-30T20:00:01.25+02:00", end_time="2026-10-30t18:00:01.5z"),
      notes="RFC 3339: any offset, fractional seconds, lower-case t and z (§5.6)")
    T("valid", "opaque-nulls", lambda d: step(d, S2)["actions"][0].update(arguments={"command": None, "env": {"X": None}}),
      notes="null inside an opaque JsonObject is data, not a typed field")
    T("valid", "chronology-inversion-warning", lambda d: step(d, S2).update(end_time="2026-10-30T18:00:01Z"),
      notes="end_time before start_time is a warning (chronology-inversion), not a violation")
    T("valid", "orphan-step-accepted", lambda d: d.append(
        {"type": "step", "trajectory_id": "elsewhere", "step": {"step_id": 1, "source": "user"}}),
      assumes={"AMB-110": "accept"})
    T("valid", "duplicate-env-names-accepted", lambda d: traj(d)["environments"][1].update(name="main") or
      step(d, S2)["actions"][0].pop("environment_name"), assumes={"AMB-108": "accept"})
    T("valid", "null-optional-field-absent", lambda d: traj(d).update(title=None), assumes={"AMB-101": "absent"})
    T("valid", "integral-float", lambda d: traj(d, SUB).update(step_count=2.0), assumes={"AMB-102": "accept"})
    T("valid", "decimal-string-integer", lambda d: step(d, S2)["metrics"].update(input_tokens="150"),
      assumes={"AMB-103": "accept"})
    T("valid", "media-prefix-ignored", lambda d: step(d, S3)["content"][1]["source"].update(media_type="audio/wav"),
      assumes={"AMB-104": "ignore"})
    T("valid", "newer-minor-unknown-names", lambda d: (
        d[META]["meta"].update(schema_version="ATIF-v2.1"), traj(d).update(future_field=1),
        d.append({"type": "checkpoint", "checkpoint": {}})) and None,
      assumes={"AMB-105": "lenient"},
      notes="Readers SHOULD accept any ATIF-v2.x minor version (Universal Reader Requirements 4)")
    E("valid", "root-branch", lambda d: d.insert(E_EV7, ev("ev-8", 8, 8, branch={"reason": "rewind"},
                                                          step={"source": "user", "content": [{"text": "Start over."}]})),
      notes="branch without after_event_id branches from root (Streaming rule 5)")
    def alias(d):
        d[E_EV6:E_EV6 + 1] = [
            ev("ev-6a", 8, 6, branch={"after_event_id": "ev-4"}),
            ev("ev-6", 8, 6, response_id="msg_2", branch={"after_event_id": "ev-6a"},
               step={"source": "agent", "content": [{"text": "done"}], "stop_reason": "completed"})]
    E("valid", "standalone-branch-alias", alias,
      notes="after_event_id may name a standalone branch event (Streaming rule 5)")
    E("valid", "late-action-on-displaced-branch", lambda d: d.insert(E_EV7, ev(
        "ev-9", 9, 7, action={"action_id": "call_x", "output": [{"text": "late"}]})) or
      d[E_EV5]["event"]["step"].update(actions=[{"action_id": "call_x", "name": "Bash"}],
                                         content=[{"text": "Let me also"}, {"action_id": "call_x"}]),
      notes="A late result for an action declared on a displaced branch folds onto that branch (Phase 1)")
    E("valid", "coalesced-upsert", lambda d: d.insert(E_EV3, ev(
        "ev-2b", 4, 2, response_id="msg_1",
        step={"source": "agent", "actions": [{"action_id": "call_1", "name": "Bash", "arguments": {"command": "git status"}}]})),
      notes="Re-declaring an action in the same response (R5/R7) is an upsert")
    E("valid", "late-metrics", lambda d: d.insert(E_EV7, ev(
        "ev-6b", 8, 6, step={"source": "agent", "metrics": {"input_tokens": 10, "output_tokens": 2}})),
      notes="R9: a metrics-only agent event attaches to the latest agent step")
    E("valid", "duplicate-event-warning", lambda d: d.insert(E_EV2, copy.deepcopy(d[E_EV1])),
      assumes={"AMB-106": "warn"})
    E("valid", "action-ref-elsewhere-in-trajectory", lambda d: d.insert(E_EV5, ev(
        "ev-4b", 6, 4, response_id="msg_3", step={"source": "agent", "content": [{"action_id": "call_1"}],
                                                   "stop_reason": "completed"})),
      assumes={"AMB-107": "trajectory"})
    E("valid", "seq-equal", lambda d: d[E_EV2]["event"].update(seq=3),
      notes="seq is non-decreasing, so equal values are allowed")
    E("valid", "seq-omitted", lambda d: [r["event"].pop("seq", None) for r in d if r["type"] == "event"] and None)

    # ---- framing ----
    T("framing", "empty-document", text="", rule="invalid-document-framing")
    T("framing", "whitespace-only", text="\n  \n", rule="invalid-document-framing")
    T("framing", "array-record", lambda d: d.__setitem__(EXT, [1, 2]), rule="invalid-document-framing")
    E("framing", "string-record", lambda d: d.__setitem__(E_EXT, "annotation"), rule="invalid-document-framing")
    T("framing", "pretty-printed", text=json.dumps(meta("trajectories"), indent=2) + "\n",
      rule="invalid-document-framing", notes="One record over several lines: NDJSON has one record per line")
    T("framing", "truncated-line", text="".join(json.dumps(r) + "\n" for r in trajectories_base()[:EXT]) +
      '{"type":"extension","trajectory_id":"traj-1","extension":{\n', rule="invalid-json")
    E("framing", "trailing-comma", text="".join(json.dumps(r) + "\n" for r in events_base()[:E_EXT]) +
      '{"type":"extension","extension":{"namespace":"com.example.x","data":{},}}\n', rule="invalid-json")
    T("framing", "no-meta", lambda d: d[SESSION:], rule="invalid-meta-header")
    E("framing", "headerless-events", lambda d: d[E_SESSION:], rule="invalid-meta-header",
      notes="Readers MAY accept headerless streams; writers MUST emit line 1 meta (Streaming rule 1)")
    T("framing", "second-meta", lambda d: d.append(meta("trajectories")), rule="invalid-meta-header")
    T("framing", "schema-version-v1", lambda d: d[META]["meta"].update(schema_version="ATIF-v1.8"), rule="invalid-schema-version")
    E("framing", "schema-version-no-minor", lambda d: d[E_META]["meta"].update(schema_version="ATIF-v2"), rule="invalid-schema-version")
    T("framing", "schema-version-leading-zero", lambda d: d[META]["meta"].update(schema_version="ATIF-v2.01"), rule="invalid-schema-version")
    E("framing", "schema-version-missing", lambda d: d[E_META]["meta"].pop("schema_version"), rule="invalid-schema-version")
    T("framing", "event-in-trajectories", lambda d: d.append(ev("ev-1", 1, 1, step={"source": "user"})), rule="invalid-record-type")
    E("framing", "step-in-events", lambda d: d.append(trajectories_base()[S1]), rule="invalid-record-type")
    T("framing", "unknown-record-type", lambda d: d.append({"type": "observation", "trajectory_id": "traj-1"}),
      rule="invalid-record-type", assumes={"AMB-105": "lenient|strict"})
    E("framing", "document-type-mismatch", lambda d: d[E_META]["meta"].update(document_type="trajectories"),
      rule="invalid-record-type", notes="Event records in a document that declares itself trajectories")
    T("framing", "document-type-unknown", lambda d: d[META]["meta"].update(document_type="trajectory"), rule="unknown-enum-value")

    # ---- schema ----
    T("schema", "step-missing-step-id", lambda d: step(d, S3).pop("step_id"), rule="schema-violation")
    T("schema", "trajectory-missing-agent", lambda d: traj(d, SUB).pop("agent"), rule="schema-violation")
    T("schema", "agent-missing-name", lambda d: traj(d, SUB)["agent"].pop("name"), rule="schema-violation")
    T("schema", "action-missing-name", lambda d: step(d, SUB_S2)["actions"][0].pop("name"), rule="schema-violation",
      notes="Action.name is Required in trajectories documents")
    T("schema", "step-missing-source", lambda d: step(d, S1).pop("source"), rule="schema-violation")
    T("envelope", "session-missing-session-id", lambda d: d[SESSION].pop("session_id") and
      d.__setitem__(META, dict(d[META], meta={k: v for k, v in d[META]["meta"].items() if k != "manifest"})),
      rule="invalid-envelope-id")
    T("schema", "step-count-string", lambda d: traj(d, SUB).update(step_count="2"), rule="schema-violation",
      assumes={"AMB-103": "reject"})
    T("schema", "step-id-fraction", lambda d: step(d, S3).update(step_id=3.5), rule="schema-violation")
    T("schema", "integral-float-rejected", lambda d: traj(d, SUB).update(step_count=2.0), rule="schema-violation",
      assumes={"AMB-102": "reject"})
    T("schema", "negative-total", lambda d: traj(d)["final_metrics"].update(total_steps=-1), rule="schema-violation")
    T("schema", "zero-step-id", lambda d: (traj(d, SUB).update(first_step_id=0), step(d, SUB_S1).update(step_id=0),
                                           step(d, SUB_S2).update(step_id=1)) and None, rule="schema-violation",
      notes="step_id minimum is 1 (first_step_id too: two places of one fault)")
    T("schema", "status-not-string", lambda d: traj(d, SUB).update(status=1), rule="schema-violation")
    T("schema", "bool-for-integer", lambda d: step(d, S2)["metrics"].update(retry_count=True), rule="schema-violation")
    T("schema", "empty-action-id", lambda d: (step(d, SUB_S2)["actions"][0].update(action_id=""),) and None,
      rule="schema-violation", notes="action_id minLength is 1")
    T("schema", "timestamp-bad-month", lambda d: step(d, S1).update(start_time="2026-13-01T00:00:00Z", end_time="2026-13-01T00:00:00Z"),
      rule="schema-violation")
    T("schema", "timestamp-no-offset", lambda d: step(d, S1).update(start_time="2026-10-30T18:00:01", end_time="2026-10-30T18:00:01"),
      rule="schema-violation")
    T("schema", "timestamp-date-only", lambda d: d[SESSION]["session"].update(start_time="2026-10-30"), rule="schema-violation")
    T("schema", "timestamp-feb-30", lambda d: d[SESSION]["session"].update(end_time="2026-02-30T00:00:00Z"), rule="schema-violation")
    T("schema", "blob-without-target", lambda d: [step(d, S3)["content"][1]["source"].pop(k) for k in ("uri", "digest")] and None,
      rule="schema-violation")
    T("schema", "blob-missing-media-type", lambda d: step(d, S3)["content"][1]["source"].pop("media_type"), rule="schema-violation")
    T("schema", "bad-extension-key", lambda d: traj(d).update(extensions={"not a namespace!": {}}), rule="schema-violation")
    T("schema", "single-label-extension-key", lambda d: traj(d).update(extensions={"annotations": {"a": 1}}), rule="schema-violation")
    T("schema", "extension-value-not-object", lambda d: traj(d).update(extensions={"com.example.x": 1}), rule="schema-violation")
    T("schema", "bad-extension-namespace", lambda d: d[EXT]["extension"].update(namespace="my extension"), rule="schema-violation")
    T("schema", "extension-missing-data", lambda d: d[EXT]["extension"].pop("data"), rule="schema-violation")
    T("schema", "root-depth", lambda d: traj(d).update(trajectory_depth=1), rule="schema-violation")
    T("schema", "root-ancestors", lambda d: traj(d).update(ancestor_trajectory_ids=["traj-0"]), rule="schema-violation")
    T("schema", "null-optional-field", lambda d: traj(d).update(title=None), rule="schema-violation", assumes={"AMB-101": "reject"})
    T("schema", "null-required-field", lambda d: step(d, S1).update(source=None), rule="schema-violation")
    T("schema", "response-status-range", lambda d: step(d, SUB_S2)["actions"][0].update(
        canonical={"type": "web_fetch", "web_fetch": {"url": "https://example.com", "response_status": 600}}), rule="schema-violation")
    T("schema", "content-not-array", lambda d: step(d, S1).update(content={"type": "text", "text": "x"}), rule="schema-violation")
    # FieldModification (modified_fields): at least one key, a non-empty redactions list, count >= 1.
    def mod(value):
        return lambda d: step(d, S1)["content"][0].update(modified_fields={"text": value})
    T("valid", "field-modifications", lambda d: (
        traj(d)["agent"].update(modified_fields={"system_instructions": {
            "redactions": [{}], "extensions": {"com.example.pipeline": {"stage": "pre-sync"}}}}),
        mod({"redactions": [{"strategy": "masked", "reason": "secret", "code": "api_key", "count": 2},
                            {"strategy": "token_replaced", "reason": "copyright"}],
             "truncation": {"original_bytes": 4096, "strategy": "head",
                            "extensions": {"com.example.trunc": {"threshold_bytes": 1024}}}})(d)) and None,
      notes="Redaction strategy and reason are open vocabularies (minLength 1); TruncationInfo carries extensions.")
    T("schema", "empty-field-modification", mod({}), rule="schema-violation",
      notes="FieldModification has minProperties 1 (SPEC.md, Field Modifications 1)")
    T("schema", "empty-redactions", mod({"redactions": []}), rule="schema-violation",
      notes="FieldModification.redactions has minItems 1")
    T("schema", "redaction-count-zero", mod({"redactions": [{"count": 0}]}), rule="schema-violation",
      notes="RedactionInfo.count has minimum 1")
    T("schema", "redaction-strategy-empty", mod({"redactions": [{"strategy": ""}]}), rule="schema-violation",
      notes="RedactionStrategy has minLength 1")
    T("schema", "truncated-fields-renamed", lambda d: step(d, S1)["content"][0].update(
        truncated_fields={"text": {"original_bytes": 4096}}), rule="unknown-field",
      notes="RC1's truncated_fields became modified_fields in the final v2.0")
    E("schema", "event-missing-id", lambda d: d[E_EV1]["event"].pop("event_id"), rule="schema-violation")
    E("schema", "event-missing-timestamp", lambda d: d[E_EV7]["event"].pop("timestamp"), rule="schema-violation")
    E("schema", "event-two-payloads", lambda d: d[E_EV7]["event"].update(action={"action_id": "call_1", "output": []}),
      rule="schema-violation")
    E("schema", "event-no-payload", lambda d: d[E_EV7]["event"].pop("trajectory"), rule="schema-violation")
    E("schema", "seq-decreases", lambda d: d[E_EV4]["event"].update(seq=4), rule="schema-violation")
    E("schema", "seq-zero", lambda d: d[E_SESSION]["event"].update(seq=0), rule="schema-violation")
    E("schema", "manifest-in-events", lambda d: d[E_META]["meta"].update(manifest={}), rule="schema-violation",
      notes="manifest is for trajectories documents only (Document Header)")
    E("schema", "action-event-missing-id", lambda d: d[E_EV3]["event"]["action"].pop("action_id"), rule="schema-violation")

    # ---- unknown fields ----
    T("fields", "trajectory-extra", lambda d: traj(d, SUB).update(foo=1), rule="unknown-field", assumes={"AMB-105": "lenient|strict"})
    T("fields", "v1-message-field", lambda d: step(d, S1).update(message="Run the auth tests."), rule="unknown-field")
    T("fields", "meta-extra", lambda d: d[META]["meta"].update(producer="x"), rule="unknown-field")
    T("fields", "envelope-extra", lambda d: d[S1].update(line=4), rule="unknown-field")
    E("fields", "action-observation", lambda d: d[E_EV3]["event"]["action"].update(observation="x"), rule="unknown-field")
    T("fields", "newer-minor-strict", lambda d: (d[META]["meta"].update(schema_version="ATIF-v2.1"), traj(d).update(future_field=1)) and None,
      rule="unknown-field", assumes={"AMB-105": "strict"})
    T("fields", "output-part-extra", lambda d: step(d, S2)["actions"][0]["output"][0].update(lang="en"), rule="unknown-field")

    # ---- envelope ----
    E("envelope", "session-event-with-trajectory-id", lambda d: d[E_SESSION].update(trajectory_id="traj-1"), rule="invalid-envelope-id")
    E("envelope", "session-event-without-session-id", lambda d: d[E_SESSION].pop("session_id"), rule="invalid-envelope-id")
    E("envelope", "step-event-without-trajectory-id", lambda d: d[E_EV7].pop("trajectory_id"), rule="invalid-envelope-id")
    T("envelope", "step-session-mismatch", lambda d: d[S3].update(session_id="sess-2"), rule="invalid-envelope-id")
    T("envelope", "step-without-trajectory-id", lambda d: d.append({"type": "step", "step": {"step_id": 1, "source": "user"}}),
      rule="invalid-envelope-id")
    T("envelope", "trajectory-without-trajectory-id", lambda d: d.append(
        {"type": "trajectory", "trajectory": {"agent": {"name": "x"}}}), rule="invalid-envelope-id")

    # ---- identity ----
    T("identity", "duplicate-trajectory", lambda d: d.append(copy.deepcopy(d[SUB])), rule="duplicate-record-id")
    T("identity", "duplicate-session", lambda d: d.insert(SESSION + 1, copy.deepcopy(d[SESSION])), rule="duplicate-record-id")
    T("identity", "action-id-in-two-steps", lambda d: step(d, S3).update(
        actions=[{"action_id": "call_1", "name": "Bash"}],
        content=step(d, S3)["content"] + [{"type": "action", "action_id": "call_1"}]), rule="duplicate-action-id")
    T("identity", "action-id-twice-in-step", lambda d: step(d, SUB_S2)["actions"].append(
        {"action_id": "sub-call-1", "name": "Read"}), rule="duplicate-action-id")
    E("identity", "action-id-in-two-responses", lambda d: d[E_EV5]["event"]["step"].update(
        actions=[{"action_id": "call_1", "name": "Bash"}], content=[{"action_id": "call_1"}]), rule="duplicate-action-id")
    T("identity", "unresolved-marker", lambda d: step(d, S2)["content"].append({"type": "action", "action_id": "call_9"}),
      rule="unresolved-action-ref")
    T("identity", "marker-to-other-step", lambda d: step(d, S3)["content"].append({"type": "action", "action_id": "call_1"}),
      rule="unresolved-action-ref")
    E("identity", "marker-to-other-response", lambda d: d[E_EV5]["event"]["step"]["content"].append({"action_id": "call_1"}),
      rule="unresolved-action-ref", assumes={"AMB-107": "step"})
    E("identity", "marker-never-declared", lambda d: d[E_EV2]["event"]["step"]["content"].append({"action_id": "call_9"}),
      rule="unresolved-action-ref")
    E("identity", "marker-to-displaced-branch", lambda d: d[E_EV6]["event"]["step"]["content"].append({"action_id": "call_x"}) or
      d[E_EV5]["event"]["step"].update(actions=[{"action_id": "call_x", "name": "Bash"}],
                                        content=[{"text": "Let me also"}, {"action_id": "call_x"}]),
      rule="unresolved-action-ref", notes="call_x is declared only on the branch ev-6 rewinds away from")
    T("identity", "unnamed-environment", lambda d: traj(d)["environments"][1].pop("name"), rule="invalid-environment-name")
    E("identity", "unnamed-environments-in-patch", lambda d: [e.pop("name") for e in d[E_EV0]["event"]["trajectory"]["environments"]] and
      d[E_EV2]["event"]["step"]["actions"][0].pop("environment_name"), rule="invalid-environment-name")
    T("identity", "duplicate-environment-name", lambda d: traj(d)["environments"][1].update(name="main") or
      step(d, S2)["actions"][0].pop("environment_name"), rule="invalid-environment-name", assumes={"AMB-108": "reject"})
    E("identity", "branch-with-action", lambda d: d[E_EV3]["event"].update(branch={"after_event_id": "ev-2"}), rule="invalid-branch")
    E("identity", "branch-with-trajectory", lambda d: d[E_EV7]["event"].update(branch={"after_event_id": "ev-4"}), rule="invalid-branch")
    E("identity", "branch-with-session", lambda d: d[E_SESSION]["event"].update(branch={}), rule="invalid-branch")
    E("identity", "branch-unknown-target", lambda d: d[E_EV6]["event"]["branch"].update(after_event_id="ev-99"), rule="invalid-branch")
    E("identity", "branch-to-trajectory-patch", lambda d: d[E_EV6]["event"]["branch"].update(after_event_id="ev-0"), rule="invalid-branch")
    E("identity", "branch-forward-reference", lambda d: d[E_EV6]["event"]["branch"].update(after_event_id="ev-7"), rule="invalid-branch")
    E("identity", "branch-other-trajectory", lambda d: d.insert(E_EV7, ev(
        "o-1", 9, 6, tid="traj-2", branch={"after_event_id": "ev-1"}, step={"source": "user", "content": [{"text": "x"}]})),
      rule="invalid-branch", notes="after_event_id resolves within the same trajectory_id")
    E("identity", "duplicate-event-rejected", lambda d: d.insert(E_EV2, copy.deepcopy(d[E_EV1])), rule="duplicate-event-id",
      assumes={"AMB-106": "reject"})

    # ---- ordering ----
    T("ordering", "session-after-trajectory", lambda d: d.insert(TRAJ, d.pop(SESSION)) or d.insert(TRAJ + 1, d.pop(TRAJ)),
      rule="session-after-trajectory")
    T("ordering", "step-before-trajectory", lambda d: d.insert(SUB, d.pop(SUB_S1)), rule="step-before-trajectory")
    T("ordering", "orphan-step", lambda d: d.append({"type": "step", "trajectory_id": "elsewhere", "step": {"step_id": 1, "source": "user"}}),
      rule="step-before-trajectory", assumes={"AMB-110": "reject"})
    T("ordering", "step-id-gap", lambda d: (step(d, S3).update(step_id=4), traj(d).update(step_count=3)) and None,
      rule="non-contiguous-step-id")
    T("ordering", "steps-out-of-order", lambda d: d.insert(S2, d.pop(S3)), rule="non-contiguous-step-id")
    T("ordering", "first-step-id-mismatch", lambda d: traj(d, SUB).update(first_step_id=2), rule="non-contiguous-step-id")
    T("ordering", "delta-gap", lambda d: (traj(d, RETRY).update(first_step_id=5), step(d, RETRY_S3).update(step_id=5)) and None,
      rule="non-contiguous-step-id", notes="The parent chain supplies steps 1..3, not 1..4 (Record Ordering 6)")
    T("ordering", "step-count-too-high", lambda d: traj(d, SUB).update(step_count=3), rule="step-count-mismatch")
    T("ordering", "first-step-id-with-zero-steps", lambda d: (traj(d, RETRY).update(step_count=0), d.pop(RETRY_S3)) and None,
      rule="step-count-mismatch")
    T("ordering", "delta-parent-missing", lambda d: traj(d, RETRY).update(parent_trajectory_id="traj-404",
                                                                         ancestor_trajectory_ids=["traj-404"]),
      rule="missing-delta-parent")
    T("ordering", "delta-parent-later", lambda d: d.__setitem__(slice(TRAJ, RETRY_S3 + 1), [d[RETRY], d[RETRY_S3], d[TRAJ], d[S1], d[S2], d[S3]]),
      rule="missing-delta-parent")
    T("ordering", "delta-without-parent", lambda d: [traj(d, RETRY).pop(k) for k in ("parent_trajectory_id", "parent_reason",
                                                                                     "parent_event_id", "parent_step_id")] and
      traj(d, RETRY).update(ancestor_trajectory_ids=[], trajectory_depth=0), rule="missing-delta-parent")
    T("ordering", "lineage-cycle", lambda d: traj(d).update(parent_trajectory_id="sub-1", parent_reason="other"), rule="lineage-cycle")
    T("ordering", "self-parent", lambda d: traj(d, SUB).update(parent_trajectory_id="sub-1"), rule="lineage-cycle")

    # ---- semantics ----
    T("semantics", "cache-exceeds-input", lambda d: step(d, S2)["metrics"].update(input_tokens=55), rule="non-inclusive-tokens")
    T("semantics", "reasoning-exceeds-output", lambda d: step(d, S2)["metrics"].update(reasoning_tokens=21), rule="non-inclusive-tokens")
    T("semantics", "cache-without-input", lambda d: step(d, S3)["metrics"].pop("input_tokens"), rule="non-inclusive-tokens")
    T("semantics", "total-cache-without-total-input", lambda d: traj(d)["final_metrics"].pop("total_input_tokens"), rule="non-inclusive-tokens")
    E("semantics", "reasoning-without-output", lambda d: d[E_EV2]["event"]["step"]["metrics"].pop("output_tokens"), rule="non-inclusive-tokens")
    T("semantics", "granular-reasoning-exceeds-output", lambda d: step(d, S2)["metrics"]["granular"][0].update(reasoning_tokens=30),
      rule="non-inclusive-tokens")
    T("semantics", "int32-overflow", lambda d: step(d, S2)["actions"][0]["canonical"]["shell_command"].update(exit_code=2 ** 31),
      rule="integer-out-of-range")
    T("semantics", "int32-underflow", lambda d: step(d, S2)["actions"][0]["canonical"]["shell_command"].update(exit_code=-(2 ** 31) - 1),
      rule="integer-out-of-range")
    E("semantics", "int64-overflow", lambda d: (d[E_EV2]["event"]["step"]["metrics"].update(output_tokens=2 ** 63),) and None,
      rule="integer-out-of-range")
    T("semantics", "int64-max-ok", lambda d: step(d, SUB_S1)["compaction"].update(tokens_before=2 ** 63 - 1))
    T("semantics", "digest-uppercase", lambda d: step(d, S3)["content"][1]["source"].update(digest="urn:sha256:" + "4A" * 32),
      rule="invalid-sha256-urn")
    E("semantics", "digest-short", lambda d: d[E_EV3]["event"]["action"]["canonical"].update(
        shell_command={"exit_code": 0}, ) or d[E_EV2]["event"]["step"]["actions"][1].update(
        canonical={"file_read": {"path": "a.py", "digest": "urn:sha256:abc"}}), rule="invalid-sha256-urn")
    E("semantics", "executor-unknown", lambda d: d[E_EV2]["event"]["step"]["actions"][0].update(executor="remote"),
      rule="unknown-enum-value", assumes={"AMB-105": "lenient|strict"})
    T("semantics", "source-unknown", lambda d: step(d, S1).update(source="tool"), rule="unknown-enum-value")
    T("semantics", "part-type-unknown", lambda d: step(d, S3)["content"][2].update(type="json"), rule="unknown-enum-value")
    T("semantics", "canonical-type-unknown", lambda d: step(d, S2)["actions"][0]["canonical"].update(type="shell"), rule="unknown-enum-value")
    T("semantics", "approval-decision-unknown", lambda d: step(d, S2)["actions"][0]["approval"].update(decision="maybe"),
      rule="unknown-enum-value")
    T("semantics", "two-payloads", lambda d: step(d, S1)["content"][0].update(data={"x": 1}), rule="invalid-content-part")
    T("semantics", "type-payload-mismatch", lambda d: step(d, S3)["content"][2].update(type="text"), rule="invalid-content-part")
    T("semantics", "part-without-type", lambda d: step(d, S1)["content"][0].pop("type"), rule="invalid-content-part",
      notes="ContentPart.type MUST be populated in trajectories documents")
    T("semantics", "action-part-in-output", lambda d: step(d, S2)["actions"][0]["output"].append({"type": "action", "action_id": "call_1"}),
      rule="invalid-content-part")
    T("semantics", "media-prefix-mismatch", lambda d: step(d, S3)["content"][1]["source"].update(media_type="audio/wav"),
      rule="invalid-content-part", assumes={"AMB-104": "reject"})
    T("semantics", "empty-part", lambda d: step(d, S1)["content"].append({"type": "text"}), rule="invalid-content-part")
    E("semantics", "event-part-no-payload", lambda d: d[E_EV1]["event"]["step"]["content"].append({}), rule="invalid-content-part")
    E("semantics", "event-part-two-payloads", lambda d: d[E_EV1]["event"]["step"]["content"][0].update(action_id="call_1"),
      rule="invalid-content-part")
    T("semantics", "two-variants", lambda d: step(d, S2)["actions"][0]["canonical"].update(script_exec={}), rule="invalid-canonical-action")
    T("semantics", "variant-type-mismatch", lambda d: step(d, S2)["actions"][0]["canonical"].update(type="file_read"),
      rule="invalid-canonical-action")
    T("semantics", "consolidated-canonical-without-type", lambda d: step(d, S2)["actions"][0]["canonical"].pop("type"),
      rule="invalid-canonical-action")
    T("semantics", "strict-variant-missing-field", lambda d: step(d, S2)["actions"][0]["canonical"]["shell_command"].pop("command"),
      rule="invalid-canonical-action")
    E("semantics", "canonical-no-variant", lambda d: d[E_EV2]["event"]["step"]["actions"][0].update(canonical={"reason": "x"}),
      rule="invalid-canonical-action")
    T("schema", "mcp-missing-tool-name", lambda d: step(d, S2)["actions"][0]["canonical"].update(
        mcp={"server_name": "github"}), rule="schema-violation")

    # ---- manifest ----
    T("manifest", "status-disagrees", lambda d: d[META]["meta"]["manifest"]["trajectories"][0]["trajectory"].update(status="running"),
      rule="manifest-mismatch")
    T("manifest", "agent-model-disagrees", lambda d: d[META]["meta"]["manifest"]["trajectories"][0]["trajectory"]["agent"].update(
        model={"name": "gpt-5"}), rule="manifest-mismatch")
    T("manifest", "no-body-trajectory", lambda d: d[META]["meta"]["manifest"]["trajectories"].append(
        {"type": "trajectory", "trajectory_id": "traj-404", "trajectory": {}}), rule="manifest-mismatch")
    T("manifest", "session-title-disagrees", lambda d: d[META]["meta"]["manifest"]["sessions"][0]["session"].update(title="Other"),
      rule="manifest-mismatch")
    T("manifest", "inline-tools", lambda d: (traj(d)["agent"].update(tools=[{"name": "Bash"}]),
                                             d[META]["meta"]["manifest"]["trajectories"][0]["trajectory"]["agent"].update(
                                                 tools=[{"name": "Bash"}])) and None, rule="manifest-inline-catalog")
    T("manifest", "partial-entries", lambda d: d[META]["meta"]["manifest"]["trajectories"].append(
        {"type": "trajectory", "trajectory_id": "sub-1", "trajectory": {"parent_trajectory_id": "traj-1"}}),
      notes="Manifest entries may populate any subset of fields")


def main():
    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir(parents=True)
    gen()
    ids = [c["id"] for c in CASES]
    assert len(ids) == len(set(ids)), "duplicate case ids"
    manifest = {"suite": "atif-v2.0-generated", "cases": CASES}
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=1) + "\n")
    print(f"{len(CASES)} cases")


if __name__ == "__main__":
    main()
