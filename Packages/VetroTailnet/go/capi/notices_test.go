package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

const selfModulePath = "github.com/comonadhq/vetro/tailnet"

type bundledNoticeCatalog struct {
	SchemaVersion     int                  `json:"schemaVersion"`
	GoVersion         string               `json:"goVersion"`
	Entries           []bundledNoticeEntry `json:"entries"`
	UnlinkedGoModules []string             `json:"unlinkedGoModules"`
}

type bundledNoticeEntry struct {
	ID           string  `json:"id"`
	Name         string  `json:"name"`
	Version      string  `json:"version"`
	License      string  `json:"license"`
	Category     string  `json:"category"`
	Notice       string  `json:"notice"`
	SourceModule *string `json:"sourceModule"`
	LicenseText  string  `json:"licenseText"`
}

// [control:client-go-notices-coverage]
func TestThirdPartyNoticesCoverAllLinkedIOSGoModulesAndGoMod(t *testing.T) {
	goRoot, err := filepath.Abs("..")
	if err != nil {
		t.Fatalf("resolve go module root: %v", err)
	}
	repoRoot := filepath.Clean(filepath.Join(goRoot, "..", "..", ".."))
	noticesPath := filepath.Join(repoRoot, "apps", "ClientApple", "Resources", "ThirdPartyNotices.json")

	raw, err := os.ReadFile(noticesPath)
	if err != nil {
		t.Fatalf("read bundled third-party notices at %s: %v", noticesPath, err)
	}
	var catalog bundledNoticeCatalog
	if err := json.Unmarshal(raw, &catalog); err != nil {
		t.Fatalf("decode %s: %v", noticesPath, err)
	}

	goVersion, goModModules, err := parseGoModFile(filepath.Join(goRoot, "go.mod"))
	if err != nil {
		t.Fatalf("parse go.mod: %v", err)
	}
	tagsBytes, err := os.ReadFile(filepath.Join(goRoot, "build-tags"))
	if err != nil {
		t.Fatalf("read build-tags: %v", err)
	}
	tags := strings.TrimSpace(string(tagsBytes))

	linkedModules, err := listLinkedIOSGoModules(goRoot, tags)
	if err != nil {
		t.Fatalf("list linked iOS Go modules: %v", err)
	}
	if _, embedded := linkedModules["github.com/tailscale/web-client-prebuilt"]; embedded {
		t.Fatalf("web-client-prebuilt must be excluded via ts_omit_webclient so React and Inter font assets are not embedded")
	}

	violations := auditGoNoticeCoverage(catalog, goVersion, goModModules, linkedModules)
	if len(violations) > 0 {
		t.Fatalf("third-party notice coverage violations:\n%s", strings.Join(violations, "\n"))
	}
}

func TestAuditGoNoticeCoverageCatchesMissingAndMismatchedModules(t *testing.T) {
	modPath := "example.com/linked"
	base := bundledNoticeCatalog{
		SchemaVersion: 1,
		GoVersion:     "1.27.4",
		Entries: []bundledNoticeEntry{
			{
				ID:          "go-runtime",
				Name:        "Go Standard Library & Runtime",
				Version:     "1.27.4",
				License:     "BSD-3-Clause",
				Category:    "goRuntime",
				Notice:      "Go runtime",
				LicenseText: "Copyright 2009 The Go Authors.",
			},
			{
				ID:           modPath,
				Name:         "Linked",
				Version:      "v1.0.0",
				License:      "MIT",
				Category:     "goModule",
				Notice:       modPath,
				SourceModule: &modPath,
				LicenseText:  "MIT License text",
			},
		},
		UnlinkedGoModules: []string{"example.com/windows-only"},
	}
	goMod := map[string]string{
		"example.com/linked":       "v1.0.0",
		"example.com/windows-only": "v0.1.0",
	}
	linked := map[string]string{
		"example.com/linked": "v1.0.0",
	}

	if got := auditGoNoticeCoverage(base, "1.27.4", goMod, linked); len(got) != 0 {
		t.Fatalf("expected clean baseline, got %v", got)
	}

	extraGoMod := map[string]string{
		"example.com/linked":       "v1.0.0",
		"example.com/windows-only": "v0.1.0",
		"example.com/untracked":    "v2.0.0",
	}
	if got := auditGoNoticeCoverage(base, "1.27.4", extraGoMod, linked); len(got) == 0 {
		t.Fatalf("expected failure when go.mod adds an unaccounted module")
	}

	extraLinked := map[string]string{
		"example.com/linked":       "v1.0.0",
		"example.com/windows-only": "v0.1.0",
	}
	if got := auditGoNoticeCoverage(base, "1.27.4", goMod, extraLinked); len(got) == 0 {
		t.Fatalf("expected failure when an unlinked module becomes linked in iOS")
	}

	bumpedLinked := map[string]string{
		"example.com/linked": "v1.1.0",
	}
	if got := auditGoNoticeCoverage(base, "1.27.4", goMod, bumpedLinked); len(got) == 0 {
		t.Fatalf("expected failure when a linked module version changes")
	}
}

func auditGoNoticeCoverage(
	catalog bundledNoticeCatalog,
	goModVersion string,
	goModModules map[string]string,
	linkedModules map[string]string,
) []string {
	var violations []string
	if catalog.SchemaVersion != 1 {
		violations = append(violations, fmt.Sprintf("schemaVersion = %d, want 1", catalog.SchemaVersion))
	}
	if catalog.GoVersion != goModVersion {
		violations = append(violations, fmt.Sprintf("goVersion = %q, want %q", catalog.GoVersion, goModVersion))
	}

	seenIDs := make(map[string]bool)
	goModuleEntries := make(map[string]bundledNoticeEntry)
	runtimeEntries := 0
	for _, entry := range catalog.Entries {
		if strings.TrimSpace(entry.ID) == "" {
			violations = append(violations, "entry has empty id")
			continue
		}
		if seenIDs[entry.ID] {
			violations = append(violations, fmt.Sprintf("duplicate entry id %q", entry.ID))
		}
		seenIDs[entry.ID] = true
		if strings.TrimSpace(entry.Name) == "" || strings.TrimSpace(entry.License) == "" || strings.TrimSpace(entry.LicenseText) == "" {
			violations = append(violations, fmt.Sprintf("entry %q is missing name, license, or licenseText", entry.ID))
		}
		switch entry.Category {
		case "goRuntime":
			runtimeEntries++
			if entry.Version != goModVersion {
				violations = append(violations, fmt.Sprintf("goRuntime version = %q, want %q", entry.Version, goModVersion))
			}
			if !strings.Contains(entry.LicenseText, "The Go Authors") {
				violations = append(violations, "goRuntime entry is missing The Go Authors copyright text")
			}
		case "goModule":
			if entry.SourceModule == nil || strings.TrimSpace(*entry.SourceModule) == "" {
				violations = append(violations, fmt.Sprintf("goModule entry %q has no sourceModule", entry.ID))
				continue
			}
			mod := *entry.SourceModule
			if _, exists := goModuleEntries[mod]; exists {
				violations = append(violations, fmt.Sprintf("duplicate goModule notice for %q", mod))
			}
			goModuleEntries[mod] = entry
		}
	}
	if runtimeEntries != 1 {
		violations = append(violations, fmt.Sprintf("goRuntime entry count = %d, want 1", runtimeEntries))
	}

	unlinkedSet := make(map[string]bool, len(catalog.UnlinkedGoModules))
	for _, mod := range catalog.UnlinkedGoModules {
		if unlinkedSet[mod] {
			violations = append(violations, fmt.Sprintf("duplicate unlinkedGoModules entry %q", mod))
		}
		unlinkedSet[mod] = true
	}

	linkedKeys := sortedKeys(linkedModules)
	for _, mod := range linkedKeys {
		wantVersion := linkedModules[mod]
		entry, ok := goModuleEntries[mod]
		if !ok {
			violations = append(violations, fmt.Sprintf("linked iOS Go module %q (%s) has no notice", mod, wantVersion))
			continue
		}
		if entry.Version != wantVersion {
			violations = append(violations, fmt.Sprintf("goModule %q version = %q, want %q", mod, entry.Version, wantVersion))
		}
		if unlinkedSet[mod] {
			violations = append(violations, fmt.Sprintf("linked iOS Go module %q is also listed in unlinkedGoModules", mod))
		}
	}

	for mod := range goModuleEntries {
		if _, ok := linkedModules[mod]; !ok {
			violations = append(violations, fmt.Sprintf("goModule notice %q is not linked into the iOS build", mod))
		}
	}

	for _, mod := range sortedKeys(goModModules) {
		_, isLinked := goModuleEntries[mod]
		isUnlinked := unlinkedSet[mod]
		if !isLinked && !isUnlinked {
			violations = append(violations, fmt.Sprintf("go.mod module %q (%s) has no notice and is not marked unlinked", mod, goModModules[mod]))
		}
		if isLinked && isUnlinked {
			violations = append(violations, fmt.Sprintf("go.mod module %q is both noticed and marked unlinked", mod))
		}
	}

	for mod := range unlinkedSet {
		if _, ok := goModModules[mod]; !ok {
			violations = append(violations, fmt.Sprintf("unlinkedGoModules entry %q is absent from go.mod", mod))
		}
	}

	slices.Sort(violations)
	return violations
}

func parseGoModFile(path string) (string, map[string]string, error) {
	file, err := os.Open(path)
	if err != nil {
		return "", nil, err
	}
	defer file.Close()

	var goVersion string
	modules := make(map[string]string)
	inRequireBlock := false
	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		line := scanner.Text()
		if idx := strings.Index(line, "//"); idx >= 0 {
			line = line[:idx]
		}
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "go ") {
			goVersion = strings.TrimSpace(strings.TrimPrefix(line, "go "))
			continue
		}
		if line == "require (" {
			inRequireBlock = true
			continue
		}
		if inRequireBlock {
			if line == ")" {
				inRequireBlock = false
				continue
			}
			fields := strings.Fields(line)
			if len(fields) >= 2 && fields[0] != selfModulePath {
				modules[fields[0]] = fields[1]
			}
			continue
		}
		if strings.HasPrefix(line, "require ") {
			fields := strings.Fields(strings.TrimPrefix(line, "require "))
			if len(fields) >= 2 && fields[0] != selfModulePath {
				modules[fields[0]] = fields[1]
			}
		}
	}
	if err := scanner.Err(); err != nil {
		return "", nil, err
	}
	if goVersion == "" {
		return "", nil, fmt.Errorf("go directive not found in %s", path)
	}
	return goVersion, modules, nil
}

func listLinkedIOSGoModules(goRoot string, tags string) (map[string]string, error) {
	modules := make(map[string]string)
	for _, arch := range []string{"arm64", "amd64"} {
		cmd := exec.Command(
			"go",
			"list",
			"-tags", tags,
			"-deps",
			"-f", "{{if .Module}}{{.Module.Path}}|{{.Module.Version}}{{end}}",
			"./capi",
		)
		cmd.Dir = goRoot
		cmd.Env = append(os.Environ(), "GOOS=ios", "GOARCH="+arch, "CGO_ENABLED=1")
		out, err := cmd.CombinedOutput()
		if err != nil {
			return nil, fmt.Errorf("go list ios/%s failed: %v\n%s", arch, err, string(out))
		}
		for _, line := range strings.Split(string(out), "\n") {
			line = strings.TrimSpace(line)
			if line == "" {
				continue
			}
			parts := strings.SplitN(line, "|", 2)
			if len(parts) != 2 || parts[0] == "" || parts[0] == selfModulePath {
				continue
			}
			modules[parts[0]] = parts[1]
		}
	}
	return modules, nil
}

func sortedKeys(values map[string]string) []string {
	keys := make([]string, 0, len(values))
	for key := range values {
		keys = append(keys, key)
	}
	slices.Sort(keys)
	return keys
}
