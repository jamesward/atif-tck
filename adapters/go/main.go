// Conformance adapter for golang.org/x/exp/eval/trajectory/atif.
//
// The package is a data binding: Go types decoded with encoding/json, without further checks.
// A document is "valid" for it when json.Unmarshal into atif.Trajectory succeeds.
//
// Speaks the adapter protocol (protocol/adapter-protocol.md) over stdin/stdout:
//
//	go run .
//
// With arguments it round-trips one document instead, writing what the package marshals back:
//
//	go run . roundtrip <path>
package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"

	"golang.org/x/exp/eval/trajectory/atif"
)

// Commit is the golang.org/x/exp commit this adapter is built against (go.mod pins it).
const Commit = "7640f1e0f9bfb5400d6448047c492fda17cdb0d8"

// How the package answers each open question (spec/v1.8/ambiguities.md), read from its source and
// checked against every case (reports/first-pass-go.md).
var interpretations = map[string]string{
	"AMB-001": "ignore", // encoding/json ignores unknown fields (and matches keys case-insensitively)
	"AMB-002": "ignore", // every step has every field
	"AMB-003": "none",   // tool_call_id is not checked
	"AMB-004": "n/a",    // media types are not checked
	"AMB-005": "ignore", // refs are not resolved
	"AMB-006": "n/a",
	"AMB-007": "n/a",       // schema_version is not read
	"AMB-008": "accept",    // steps is a plain slice
	"AMB-009": "unchecked", // timestamps are strings
	"AMB-010": "reject",    // encoding/json does not decode 1.0 into an int
	"AMB-011": "1.0",
	"AMB-012": "allow",
	"AMB-013": "null-is-absent",
	"AMB-015": "unchecked",
	"AMB-016": "last-wins", // encoding/json keeps the last value
	"AMB-017": "reject",    // NaN is not JSON
}

type request struct {
	ID      int             `json:"id"`
	Op      string          `json:"op"`
	Path    string          `json:"path"`
	Options map[string]bool `json:"options"`
}

type violation struct {
	Rule    *string `json:"rule"`
	Pointer *string `json:"pointer"`
	Message string  `json:"message"`
}

type validateResult struct {
	Valid      bool        `json:"valid"`
	Violations []violation `json:"violations"`
	Warnings   []violation `json:"warnings"`
}

type response struct {
	ID     *int   `json:"id"`
	OK     bool   `json:"ok"`
	Result any    `json:"result,omitempty"`
	Error  string `json:"error,omitempty"`
}

func capabilities() any {
	return map[string]any{
		"name":        "golang.org/x/exp/eval/trajectory/atif",
		"version":     Commit,
		"description": "json.Unmarshal into atif.Trajectory",
		// It doesn't read schema_version, so it reads every version alike.
		"spec_versions": []string{"1.0", "1.1", "1.2", "1.3", "1.4", "1.5", "1.6", "1.7", "1.8"},
		"roles":         []string{"validator"},
		"ops":           []string{"capabilities", "validate", "shutdown"},
		// ContentPart models text and image parts only; audio's duration_sec has no field.
		"profiles":         []string{"core", "multimodal", "subagents"},
		"reports_rule_ids": false,
		"interpretations":  interpretations,
	}
}

func document(path string) ([]byte, error) {
	if fi, err := os.Stat(path); err == nil && fi.IsDir() {
		path = filepath.Join(path, "trajectory.json")
	}
	return os.ReadFile(path)
}

func validate(path string) (validateResult, error) {
	data, err := document(path)
	if err != nil {
		return validateResult{}, err
	}
	var t atif.Trajectory
	if err := json.Unmarshal(data, &t); err != nil {
		return validateResult{Valid: false, Violations: []violation{{Message: err.Error()}}, Warnings: []violation{}}, nil
	}
	return validateResult{Valid: true, Violations: []violation{}, Warnings: []violation{}}, nil
}

func roundtrip(path string) error {
	data, err := document(path)
	if err != nil {
		return err
	}
	var t atif.Trajectory
	if err := json.Unmarshal(data, &t); err != nil {
		return err
	}
	out, err := json.MarshalIndent(t, "", "  ")
	if err != nil {
		return err
	}
	_, err = os.Stdout.Write(append(out, '\n'))
	return err
}

func main() {
	if len(os.Args) == 3 && os.Args[1] == "roundtrip" {
		if err := roundtrip(os.Args[2]); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 1<<20), 1<<26)
	out := json.NewEncoder(os.Stdout)
	for in.Scan() {
		var r request
		if err := json.Unmarshal(in.Bytes(), &r); err != nil {
			out.Encode(response{OK: false, Error: "bad request: " + err.Error()})
			continue
		}
		id := r.ID
		switch r.Op {
		case "capabilities":
			out.Encode(response{ID: &id, OK: true, Result: capabilities()})
		case "validate":
			res, err := validate(r.Path)
			if err != nil {
				out.Encode(response{ID: &id, OK: false, Error: err.Error()})
			} else {
				out.Encode(response{ID: &id, OK: true, Result: res})
			}
		case "shutdown":
			return
		default:
			out.Encode(response{ID: &id, OK: false, Error: "unsupported op " + r.Op})
		}
	}
}
