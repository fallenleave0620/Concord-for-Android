package main

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"gopkg.in/yaml.v3"
)

func runIPv6(args []string) error {
	return runSwitch(args, "ipv6", "ipv6")
}

func runDNSShare(args []string) error {
	return runSwitch(args, "dns-share", "shared-dns")
}

func runSwitch(args []string, cmd, key string) error {
	if len(args) < 2 || !filepath.IsAbs(args[1]) {
		return badState
	}
	d, err := readState(args[1])
	if err != nil {
		return err
	}
	if args[0] == cmd+"-get" && len(args) == 2 {
		value := d.ipv6
		if key == "autostart" {
			value = d.autostart
		} else if key == "shared-dns" {
			value = d.sharedDNS
		}
		_, err = fmt.Println(value)
		return err
	}
	if args[0] != cmd+"-set" || len(args) != 3 || (args[2] != "true" && args[2] != "false") {
		return badState
	}
	var patch yaml.Node
	if err := patch.Encode(map[string]bool{key: args[2] == "true"}); err != nil {
		return err
	}
	return d.writePatch(args[1], &patch)
}

// Decode the effective mapping so quoted keys and YAML merges obey the same rules.
func validLocalProfile(profile []byte) bool {
	var top map[string]yaml.Node
	dec := yaml.NewDecoder(strings.NewReader(string(profile)))
	if dec.Decode(&top) != nil || top == nil || dec.Decode(new(any)) != io.EOF {
		return false
	}
	for key := range top {
		switch key {
		case "port", "mixed-port", "redir-port", "socks-port", "tproxy-port", "allow-lan", "bind-address", "secret", "tun", "listeners":
			return false
		}
		if strings.HasPrefix(key, "external-controller") || strings.HasPrefix(key, "external-ui") {
			return false
		}
	}
	return true
}

func stockProfile(s string) bool {
	for _, base := range []string{defaultsYAML, strings.ReplaceAll(defaultsYAML, "ipv6: false", "ipv6: true")} {
		if s == base || s == strings.Replace(base, "Concord for Android", "Concord Root", 1) {
			return true
		}
	}
	return false
}

func readSwitch(name string) (bool, error) {
	raw, err := regular(name)
	if os.IsNotExist(err) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	v := strings.TrimSpace(string(raw))
	if v != "true" && v != "false" {
		return false, badState
	}
	return v == "true", nil
}

func renderNetwork(body, mode string) (string, error) {
	on, err := readSwitch("ipv6")
	if err != nil {
		return "", err
	}
	if mode != "tun" && mode != "tproxy" {
		return applyIPv6(body, on)
	}
	shared, err := readSwitch("shared-dns")
	if err != nil {
		return "", err
	}
	dns := object{"enable": true, "listen": "127.0.0.1:1053"}
	if shared {
		b, err := regular("apps")
		if err != nil {
			return "", err
		}
		policy, _, _ := strings.Cut(string(b), "\n")
		switch strings.TrimSpace(policy) {
		case "all":
		case "allow", "deny":
			dns["enhanced-mode"] = "redir-host"
		default:
			return "", badState
		}
	}
	return applyNetwork(body, on, dns)
}

func applyIPv6(body string, on bool) (string, error) {
	return applyNetwork(body, on, nil)
}

// Override only the generated document. Keep ordered policies and custom DNS servers.
func applyNetwork(body string, on bool, overrides object) (string, error) {
	var doc, patch yaml.Node
	dec := yaml.NewDecoder(strings.NewReader(body))
	if dec.Decode(&doc) != nil || dec.Decode(new(yaml.Node)) != io.EOF || len(doc.Content) != 1 || doc.Content[0].Kind != yaml.MappingNode {
		return "", badState
	}
	top := doc.Content[0]
	for i := 0; i < len(top.Content); i += 2 {
		if top.Content[i].Value != "dns" {
			continue
		}
		dns := top.Content[i+1]
		if dns.Kind == yaml.AliasNode {
			if dns.Alias == nil || dns.Alias.Kind != yaml.MappingNode {
				return "", badState
			}
			// Override the alias locally rather than changing its other users.
			top.Content[i+1] = &yaml.Node{Kind: yaml.MappingNode, Content: []*yaml.Node{{Kind: yaml.ScalarNode, Tag: "!!merge", Value: "<<"}, dns}}
		} else if dns.Kind != yaml.MappingNode {
			return "", badState
		}
	}
	if overrides == nil {
		overrides = object{}
	} else if err := checkDNS(top, overrides); err != nil {
		return "", err
	}
	overrides["ipv6"] = on
	if err := patch.Encode(object{"ipv6": on, "dns": overrides}); err != nil {
		return "", err
	}
	patchSettings(top, &patch)
	b, err := yaml.Marshal(&doc)
	if err != nil || len(b) >= 16<<20 {
		return "", badState
	}
	return string(b), nil
}
