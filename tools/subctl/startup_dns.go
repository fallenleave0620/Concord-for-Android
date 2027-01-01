package main

import (
	"os"

	"gopkg.in/yaml.v3"
)

// Return a fixed vocabulary only. A missing mode is not evidence of fake IP.
func startupDNS() string {
	const path = "candidate.yaml"
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() > 17<<20 {
		return "unknown"
	}
	var profile struct {
		DNS struct {
			Enable bool
			Mode   string `yaml:"enhanced-mode"`
		}
	}
	b, err := regular(path)
	if err != nil || yaml.Unmarshal(b, &profile) != nil {
		return "unknown"
	}
	if !profile.DNS.Enable {
		return "off"
	}
	switch profile.DNS.Mode {
	case "fake-ip", "redir-host":
		return profile.DNS.Mode
	default:
		return "default"
	}
}
