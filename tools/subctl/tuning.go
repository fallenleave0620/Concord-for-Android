package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"os"
	"path/filepath"

	"gopkg.in/yaml.v3"
)

const tuningFile = "tuning.json"

type tuning struct {
	Mode      string `json:"mode"`
	Limit     int    `json:"limit"`
	Margin    int    `json:"margin"`
	Interval  int    `json:"interval"`
	Tolerance int    `json:"tolerance"`
}

func defaultTuning() tuning { return tuning{Mode: "inherit", Interval: 300} }

func (t tuning) valid() bool {
	switch t.Mode {
	case "inherit", "off", "gentle", "active":
	default:
		return false
	}
	validMiB := func(v int) bool { return v == 0 || v >= 64 && v <= 4096 }
	// The core resumes below limit - 4*margin. Zero means the core default.
	return (t.Limit == 0 || t.Margin*4 < t.Limit) && validMiB(t.Limit) && validMiB(t.Margin) && t.Interval >= 30 && t.Interval <= 3600 && t.Tolerance >= 0 && t.Tolerance <= 2000
}

// JSON clients submit all five fields, without case aliases, nulls or duplicates.
func decodeTuning(b []byte) (t tuning, err error) {
	dec := json.NewDecoder(bytes.NewReader(b))
	if tok, e := dec.Token(); e != nil || tok != json.Delim('{') {
		return t, badState
	}
	fields := map[string]any{"mode": &t.Mode, "limit": &t.Limit, "margin": &t.Margin, "interval": &t.Interval, "tolerance": &t.Tolerance}
	for dec.More() {
		tok, e := dec.Token()
		key, ok := tok.(string)
		dst := fields[key]
		var raw json.RawMessage
		if e != nil || !ok || dst == nil || dec.Decode(&raw) != nil || string(raw) == "null" || json.Unmarshal(raw, dst) != nil {
			return t, badState
		}
		delete(fields, key)
	}
	if tok, e := dec.Token(); e != nil || tok != json.Delim('}') || len(fields) != 0 || dec.Decode(new(any)) != io.EOF || !t.valid() {
		return t, badState
	}
	return t, nil
}

func runTuning(args []string) (tuning, error) {
	if len(args) < 2 || !filepath.IsAbs(args[1]) {
		return tuning{}, badState
	}
	root := args[1]
	d, err := readState(root)
	if err != nil {
		return tuning{}, err
	}
	if args[0] == "tune-get" && len(args) == 2 {
		return d.tuning, nil
	}
	if args[0] != "tune-set" || len(args) != 3 || len(args[2]) > 1024 {
		return tuning{}, badState
	}
	b, err := base64.StdEncoding.Strict().DecodeString(args[2])
	if err != nil {
		return tuning{}, badState
	}
	next, err := decodeTuning(b)
	if err != nil {
		return tuning{}, err
	}
	if next == d.tuning {
		return next, nil
	}
	var patch yaml.Node
	if err = patch.Encode(map[string]tuning{"tuning": next}); err != nil {
		return tuning{}, err
	}
	return next, d.writePatch(root, &patch)
}

func (d diskState) writePatch(root string, patch *yaml.Node) error {
	patchSettings(d.document.Content[0], patch)
	data, err := yaml.Marshal(&d.document)
	if err != nil {
		return err
	}
	path := filepath.Join(root, settingsFile)
	old, err := regular(path)
	if err != nil || sha256.Sum256(old) != d.digests[settingsFile] {
		return badState
	}
	return atomicStateFile(path, data)
}

func loadTuning() (tuning, error) {
	b, err := regular(tuningFile)
	if os.IsNotExist(err) {
		return defaultTuning(), nil
	}
	if err != nil {
		return tuning{}, err
	}
	return decodeTuning(b)
}

// Apply to the generated body only. Never round-trip the persistent Clash
// file through a map: DNS policy order, comments and anchors are significant.
func (t tuning) apply(body string, aggregate bool) (string, error) {
	if t.Mode == "inherit" && (!aggregate || t == defaultTuning()) {
		return body, nil
	}
	var doc yaml.Node
	if yaml.Unmarshal([]byte(body), &doc) != nil || len(doc.Content) != 1 || doc.Content[0].Kind != yaml.MappingNode {
		return "", badState
	}
	top := doc.Content[0]
	if t.Mode != "inherit" {
		enabled := t.Mode != "off"
		limit, margin := t.Limit, t.Margin
		if !enabled {
			limit, margin = 0, 0
		}
		var fields yaml.Node
		if err := fields.Encode(map[string]any{"memory-watchdog": enabled, "memory-report-only": t.Mode == "gentle", "memory-limit": int64(limit) << 20, "memory-safety-margin": int64(margin) << 20}); err != nil {
			return "", err
		}
		patchSettings(top, &fields)
	}
	if aggregate {
		var patch yaml.Node
		if err := patch.Encode(map[string]int{"interval": t.Interval, "tolerance": t.Tolerance}); err != nil {
			return "", err
		}
		for i := 0; i < len(top.Content); i += 2 {
			if top.Content[i].Value != "proxy-groups" {
				continue
			}
			for _, group := range top.Content[i+1].Content {
				for j := 0; j < len(group.Content); j += 2 {
					if group.Content[j].Value == "type" && group.Content[j+1].Value == "smart" {
						patchSettings(group, &patch)
						break
					}
				}
			}
		}
	}
	b, err := yaml.Marshal(&doc)
	if err != nil || len(b) >= 16<<20 {
		return "", badState
	}
	return string(b), nil
}
