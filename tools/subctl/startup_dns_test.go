package main

import (
	"os"
	"testing"
)

func TestStartupDNS(t *testing.T) {
	t.Chdir(t.TempDir())
	for input, want := range map[string]string{
		"dns: {enable: true, enhanced-mode: fake-ip}":    "fake-ip",
		"dns: {enable: true, enhanced-mode: redir-host}": "redir-host",
		"dns: {enable: false}":                           "off",
		"dns: {enable: true}":                            "default",
		"dns: [":                                         "unknown",
	} {
		if err := os.WriteFile("candidate.yaml", []byte(input), 0600); err != nil {
			t.Fatal(err)
		}
		if got := startupDNS(); got != want {
			t.Fatalf("got %s, want %s", got, want)
		}
	}
}
