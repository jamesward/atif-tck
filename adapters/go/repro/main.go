// Reproduces the writer findings in reports/first-pass-go.md: what atif.Trajectory marshals to.
//
//	cd adapters/go && go run ./repro
package main

import (
	"encoding/json"
	"fmt"

	"golang.org/x/exp/eval/trajectory/atif"
)

func show(name string, v any) {
	out, err := json.Marshal(v)
	fmt.Printf("%-44s %s %v\n", name, out, err)
}

func roundtrip(name, doc string, part func(atif.Trajectory) any) {
	var t atif.Trajectory
	if err := json.Unmarshal([]byte(doc), &t); err != nil {
		fmt.Printf("%-44s unmarshal: %v\n", name, err)
		return
	}
	show(name, part(t))
}

func main() {
	show("tool call built without Arguments", atif.ToolCall{ToolCallID: "c", FunctionName: "f"})
	roundtrip("empty text part", `{"steps":[{"step_id":1,"source":"user","message":[{"type":"text","text":""}]}]}`,
		func(t atif.Trajectory) any { return t.Steps[0].Message })
	roundtrip("v1.6 with session_id \"\"", `{"schema_version":"ATIF-v1.6","session_id":"","agent":{"name":"a","version":"1"},"steps":[]}`,
		func(t atif.Trajectory) any { return t })
	roundtrip("embedded subagent with trajectory_id \"\"", `{"subagent_trajectories":[{"trajectory_id":"","agent":{"name":"a","version":"1"},"steps":[]}]}`,
		func(t atif.Trajectory) any { return t.SubagentTrajectories[0].TrajectoryID == "" })
	roundtrip("cached_tokens 0", `{"steps":[{"step_id":1,"source":"agent","message":"x","metrics":{"prompt_tokens":10,"cached_tokens":0}}]}`,
		func(t atif.Trajectory) any { return t.Steps[0].Metrics })
	roundtrip("observation result without content", `{"steps":[{"step_id":1,"source":"agent","message":"x","observation":{"results":[{"source_call_id":"c"}]}}]}`,
		func(t atif.Trajectory) any { return t.Steps[0].Observation })
	roundtrip("message []", `{"steps":[{"step_id":1,"source":"user","message":[]}]}`,
		func(t atif.Trajectory) any { return t.Steps[0].Message })
	roundtrip("audio part", `{"steps":[{"step_id":1,"source":"user","message":[{"type":"audio","source":{"media_type":"audio/wav","path":"a.wav","duration_sec":3.2}}]}]}`,
		func(t atif.Trajectory) any { return t.Steps[0].Message })
	roundtrip("key matched case-insensitively", `{"Schema_Version":"ATIF-v1.8","STEPS":[{"Step_ID":1,"SOURCE":"user","Message":"hi"}]}`,
		func(t atif.Trajectory) any { return t })
}
