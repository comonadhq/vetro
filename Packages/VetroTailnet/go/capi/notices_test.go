package main

import (
	"encoding/json"
	"fmt"
	"io"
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

type goListPackage struct {
	ImportPath string        `json:"ImportPath"`
	Dir        string        `json:"Dir"`
	Module     *goListModule `json:"Module"`
}

type goListModule struct {
	Path    string        `json:"Path"`
	Version string        `json:"Version"`
	Dir     string        `json:"Dir"`
	Replace *goListModule `json:"Replace"`
}

type linkedGoModuleInfo struct {
	Version     string
	Dir         string
	PackageDirs map[string]bool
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

	linkedInfos, err := listLinkedIOSGoModuleInfos(goRoot, tags)
	if err != nil {
		t.Fatalf("list linked iOS Go modules: %v", err)
	}
	if _, embedded := linkedInfos["github.com/tailscale/web-client-prebuilt"]; embedded {
		t.Fatalf("web-client-prebuilt must be excluded via ts_omit_webclient so React and Inter font assets are not embedded")
	}

	linkedModules := make(map[string]string, len(linkedInfos))
	for mod, info := range linkedInfos {
		linkedModules[mod] = info.Version
	}

	violations := auditGoNoticeCoverage(catalog, goVersion, goModModules, linkedModules)
	textViolations, err := auditUpstreamVerbatimTexts(catalog, linkedInfos)
	if err != nil {
		t.Fatalf("audit upstream license texts: %v", err)
	}
	violations = append(violations, textViolations...)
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

func TestParseGoModHandlesTabRequireAndReplaceDirectives(t *testing.T) {
	dir := t.TempDir()
	modFile := filepath.Join(dir, "go.mod")
	contents := "module example.com/test\n\n" +
		"go\t1.27.4\n\n" +
		"require\texample.com/tabmod v1.2.3\n" +
		"require\texample.com/orig v1.0.0\n" +
		"require\texample.com/precedence v1.2.0\n" +
		"require\texample.com/dup v1.0.0\n" +
		"require\texample.com/dup v1.1.0\n" +
		"replace\texample.com/orig => example.com/fork v1.9.0\n" +
		"replace\texample.com/precedence => example.com/wild v1.0.0\n" +
		"replace\texample.com/precedence v1.2.0 => example.com/exact v1.3.0\n" +
		"replace\texample.com/dup v1.0.0 => example.com/other v1.9.0\n"
	if err := os.WriteFile(modFile, []byte(contents), 0o600); err != nil {
		t.Fatalf("write temp go.mod: %v", err)
	}
	goVersion, modules, err := parseGoModFile(modFile)
	if err != nil {
		t.Fatalf("parseGoModFile failed: %v", err)
	}
	if goVersion != "1.27.4" {
		t.Fatalf("goVersion = %q, want 1.27.4", goVersion)
	}
	if modules["example.com/tabmod"] != "v1.2.3" {
		t.Fatalf("missing tab-separated require: got %v", modules)
	}
	if modules["example.com/fork"] != "v1.9.0" {
		t.Fatalf("expected effective replacement example.com/fork v1.9.0, got %v", modules)
	}
	if _, hasOld := modules["example.com/orig"]; hasOld {
		t.Fatalf("replaced module example.com/orig must not remain in effective map: %v", modules)
	}
	if modules["example.com/exact"] != "v1.3.0" {
		t.Fatalf("expected version-specific replacement example.com/exact v1.3.0 to beat earlier wildcard, got %v", modules)
	}
	if _, hasWild := modules["example.com/wild"]; hasWild {
		t.Fatalf("wildcard replacement must not override version-specific replacement: %v", modules)
	}
	if modules["example.com/other"] != "v1.9.0" || modules["example.com/dup"] != "v1.1.0" {
		t.Fatalf("expected repeated require to preserve both replaced v1.0.0 and kept v1.1.0, got %v", modules)
	}

	replaced := effectiveGoListModule(&goListModule{
		Path:    "example.com/orig",
		Version: "v1.0.0",
		Dir:     "/old/dir",
		Replace: &goListModule{
			Path:    "example.com/fork",
			Version: "v1.9.0",
			Dir:     "/fork/dir",
		},
	})
	if replaced.Path != "example.com/fork" || replaced.Version != "v1.9.0" || replaced.Dir != "/fork/dir" {
		t.Fatalf("effectiveGoListModule returned %+v, want fork metadata", replaced)
	}
}

func TestParseGoModRejectsConflictingEffectiveReplacementVersions(t *testing.T) {
	dir := t.TempDir()
	modFile := filepath.Join(dir, "go.mod")
	contents := "module example.com/test\n\n" +
		"go 1.27.4\n\n" +
		"require (\n" +
		"\texample.com/a v1.0.0\n" +
		"\texample.com/b v1.0.0\n" +
		")\n\n" +
		"replace (\n" +
		"\texample.com/a => example.com/fork v1.1.0\n" +
		"\texample.com/b => example.com/fork v1.2.0\n" +
		")\n"
	if err := os.WriteFile(modFile, []byte(contents), 0o600); err != nil {
		t.Fatalf("write temp go.mod: %v", err)
	}
	_, modules, err := parseGoModFile(modFile)
	if err == nil {
		t.Fatalf("expected error for conflicting replacement versions of example.com/fork, got modules=%v", modules)
	}
	for _, want := range []string{"example.com/fork", "v1.1.0", "v1.2.0"} {
		if !strings.Contains(err.Error(), want) {
			t.Fatalf("error %q missing expected token %q", err.Error(), want)
		}
	}

	linked := make(map[string]*linkedGoModuleInfo)
	if err := recordLinkedIOSGoModule(linked, &goListModule{Path: "example.com/fork", Version: "v1.1.0", Dir: "/a"}, "/a"); err != nil {
		t.Fatalf("first linked module failed: %v", err)
	}
	if err := recordLinkedIOSGoModule(linked, &goListModule{Path: "example.com/fork", Version: "v1.2.0", Dir: "/b"}, "/b"); err == nil {
		t.Fatalf("expected error when linked iOS Go modules resolve same path to two versions")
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

func auditUpstreamVerbatimTexts(
	catalog bundledNoticeCatalog,
	linkedInfos map[string]*linkedGoModuleInfo,
) ([]string, error) {
	var violations []string
	gorootOut, err := exec.Command("go", "env", "GOROOT").Output()
	if err != nil {
		return nil, fmt.Errorf("go env GOROOT: %w", err)
	}
	goroot := strings.TrimSpace(string(gorootOut))

	var runtimeEntry *bundledNoticeEntry
	goModuleEntries := make(map[string]bundledNoticeEntry)
	for i := range catalog.Entries {
		entry := &catalog.Entries[i]
		switch entry.Category {
		case "goRuntime":
			runtimeEntry = entry
		case "goModule":
			if entry.SourceModule != nil {
				goModuleEntries[*entry.SourceModule] = *entry
			}
		}
	}

	if runtimeEntry != nil {
		normalizedRuntime := normalizeNoticeText(runtimeEntry.LicenseText)
		for _, fileName := range []string{"LICENSE", "PATENTS"} {
			upstream, foundPath, err := readGoToolchainLegalFile(goroot, fileName)
			if err != nil {
				return nil, err
			}
			if !strings.Contains(normalizedRuntime, normalizeNoticeText(upstream)) {
				violations = append(violations, fmt.Sprintf("go-runtime notice omits verbatim text from %s", foundPath))
			}
		}
	}

	modNames := make([]string, 0, len(linkedInfos))
	for mod := range linkedInfos {
		modNames = append(modNames, mod)
	}
	slices.Sort(modNames)

	for _, mod := range modNames {
		entry, ok := goModuleEntries[mod]
		if !ok {
			continue
		}
		normalizedBundled := normalizeNoticeText(entry.LicenseText)
		legalFiles, err := collectModuleLegalFiles(linkedInfos[mod])
		if err != nil {
			return nil, fmt.Errorf("collect legal files for %s: %w", mod, err)
		}
		if len(legalFiles) == 0 {
			violations = append(violations, fmt.Sprintf("linked module %q has no upstream LICENSE file on disk", mod))
			continue
		}
		for _, legalPath := range legalFiles {
			raw, err := os.ReadFile(legalPath)
			if err != nil {
				return nil, err
			}
			rel, _ := filepath.Rel(linkedInfos[mod].Dir, legalPath)
			if !strings.Contains(normalizedBundled, normalizeNoticeText(string(raw))) {
				violations = append(violations, fmt.Sprintf("notice for %q omits verbatim text from %s", mod, rel))
			}
		}
	}

	slices.Sort(violations)
	return violations, nil
}

func readGoToolchainLegalFile(goroot string, fileName string) (string, string, error) {
	candidates := []string{
		filepath.Join(goroot, fileName),
		filepath.Join(filepath.Dir(goroot), fileName),
	}
	for _, candidate := range candidates {
		raw, err := os.ReadFile(candidate)
		if err == nil {
			return string(raw), candidate, nil
		}
	}
	return "", "", fmt.Errorf("Go toolchain %s not found under %s", fileName, goroot)
}

func collectModuleLegalFiles(info *linkedGoModuleInfo) ([]string, error) {
	if info.Dir == "" {
		return nil, nil
	}
	seen := make(map[string]bool)
	var files []string
	scanDir := func(dir string) error {
		entries, err := os.ReadDir(dir)
		if err != nil {
			return err
		}
		for _, item := range entries {
			if item.IsDir() {
				continue
			}
			name := item.Name()
			if !isLegalNoticeFileName(name) {
				continue
			}
			fullPath := filepath.Join(dir, name)
			if !seen[fullPath] {
				seen[fullPath] = true
				files = append(files, fullPath)
			}
		}
		return nil
	}

	if err := scanDir(info.Dir); err != nil {
		return nil, err
	}
	for pkgDir := range info.PackageDirs {
		cur := pkgDir
		for cur != "" && strings.HasPrefix(cur, info.Dir) {
			if err := scanDir(cur); err != nil {
				return nil, err
			}
			if cur == info.Dir {
				break
			}
			parent := filepath.Dir(cur)
			if parent == cur {
				break
			}
			cur = parent
		}
	}
	slices.Sort(files)
	return files, nil
}

func isLegalNoticeFileName(name string) bool {
	lower := strings.ToLower(name)
	if strings.HasSuffix(lower, ".go") || strings.HasSuffix(lower, ".tmpl") {
		return false
	}
	for _, prefix := range []string{"license", "copying", "notice", "patent"} {
		if strings.HasPrefix(lower, prefix) {
			return true
		}
	}
	return false
}

func normalizeNoticeText(text string) string {
	text = strings.ReplaceAll(text, "\r\n", "\n")
	lines := strings.Split(text, "\n")
	for i := range lines {
		lines[i] = strings.TrimRight(lines[i], " \t")
	}
	return strings.TrimSpace(strings.Join(lines, "\n"))
}

type goModEditJSON struct {
	Go      string         `json:"Go"`
	Require []goModRequire `json:"Require"`
	Replace []goModReplace `json:"Replace"`
}

type goModRequire struct {
	Path    string `json:"Path"`
	Version string `json:"Version"`
}

type goModReplace struct {
	Old goModRequire `json:"Old"`
	New goModRequire `json:"New"`
}

func parseGoModFile(path string) (string, map[string]string, error) {
	cmd := exec.Command("go", "mod", "edit", "-json", path)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return "", nil, fmt.Errorf("go mod edit -json %s: %v\n%s", path, err, string(out))
	}
	var parsed goModEditJSON
	if err := json.Unmarshal(out, &parsed); err != nil {
		return "", nil, fmt.Errorf("decode go mod edit json: %w", err)
	}
	if parsed.Go == "" {
		return "", nil, fmt.Errorf("go directive not found in %s", path)
	}
	requires := make([]goModRequire, 0, len(parsed.Require))
	for _, req := range parsed.Require {
		if req.Path != "" && req.Path != selfModulePath {
			requires = append(requires, req)
		}
	}
	slices.SortFunc(requires, func(a, b goModRequire) int {
		if a.Path != b.Path {
			return strings.Compare(a.Path, b.Path)
		}
		return strings.Compare(a.Version, b.Version)
	})
	exactReplaces := make(map[goModRequire]goModRequire)
	wildcardReplaces := make(map[string]goModRequire)
	for _, rep := range parsed.Replace {
		if rep.Old.Version != "" {
			exactReplaces[rep.Old] = rep.New
		} else {
			wildcardReplaces[rep.Old.Path] = rep.New
		}
	}
	versionsByPath := make(map[string]map[string]bool, len(requires))
	for _, req := range requires {
		modPath := req.Path
		currentVer := req.Version
		replacement, ok := exactReplaces[goModRequire{Path: modPath, Version: currentVer}]
		if !ok {
			replacement, ok = wildcardReplaces[modPath]
		}
		effectivePath := modPath
		effectiveVersion := currentVer
		if ok {
			effectivePath = replacement.Path
			effectiveVersion = replacement.Version
			if effectiveVersion == "" {
				effectiveVersion = currentVer
			}
			if effectivePath == "" || effectivePath == selfModulePath {
				continue
			}
		}
		if versionsByPath[effectivePath] == nil {
			versionsByPath[effectivePath] = make(map[string]bool)
		}
		versionsByPath[effectivePath][effectiveVersion] = true
	}
	resolved := make(map[string]string, len(versionsByPath))
	paths := make([]string, 0, len(versionsByPath))
	for path := range versionsByPath {
		paths = append(paths, path)
	}
	slices.Sort(paths)
	for _, modPath := range paths {
		versions := make([]string, 0, len(versionsByPath[modPath]))
		for version := range versionsByPath[modPath] {
			versions = append(versions, version)
		}
		slices.Sort(versions)
		if len(versions) > 1 {
			return "", nil, fmt.Errorf(
				"effective go.mod module %q resolves to multiple versions (%s)",
				modPath, strings.Join(versions, ", "),
			)
		}
		resolved[modPath] = versions[0]
	}
	return parsed.Go, resolved, nil
}

func effectiveGoListModule(mod *goListModule) *goListModule {
	if mod == nil {
		return nil
	}
	if mod.Replace != nil {
		resolved := *mod.Replace
		if resolved.Path == "" {
			resolved.Path = mod.Path
		}
		if resolved.Version == "" {
			resolved.Version = mod.Version
		}
		if resolved.Dir == "" {
			resolved.Dir = mod.Dir
		}
		return &resolved
	}
	return mod
}

func recordLinkedIOSGoModule(
	modules map[string]*linkedGoModuleInfo,
	effective *goListModule,
	pkgDir string,
) error {
	if effective == nil || effective.Path == "" || effective.Path == selfModulePath {
		return nil
	}
	info := modules[effective.Path]
	if info == nil {
		info = &linkedGoModuleInfo{
			Version:     effective.Version,
			Dir:         effective.Dir,
			PackageDirs: make(map[string]bool),
		}
		modules[effective.Path] = info
	} else if info.Version != effective.Version {
		versions := []string{info.Version, effective.Version}
		slices.Sort(versions)
		return fmt.Errorf(
			"linked iOS Go module %q resolves to multiple versions (%s)",
			effective.Path, strings.Join(versions, ", "),
		)
	}
	if pkgDir != "" {
		info.PackageDirs[pkgDir] = true
	}
	return nil
}

func listLinkedIOSGoModuleInfos(goRoot string, tags string) (map[string]*linkedGoModuleInfo, error) {
	modules := make(map[string]*linkedGoModuleInfo)
	for _, arch := range []string{"arm64", "amd64"} {
		cmd := exec.Command("go", "list", "-tags", tags, "-deps", "-json", "./capi")
		cmd.Dir = goRoot
		cmd.Env = append(os.Environ(), "GOOS=ios", "GOARCH="+arch, "CGO_ENABLED=1")
		out, err := cmd.CombinedOutput()
		if err != nil {
			return nil, fmt.Errorf("go list ios/%s failed: %v\n%s", arch, err, string(out))
		}
		decoder := json.NewDecoder(strings.NewReader(string(out)))
		for {
			var pkg goListPackage
			if err := decoder.Decode(&pkg); err == io.EOF {
				break
			} else if err != nil {
				return nil, fmt.Errorf("decode go list json for ios/%s: %w", arch, err)
			}
			effective := effectiveGoListModule(pkg.Module)
			if err := recordLinkedIOSGoModule(modules, effective, pkg.Dir); err != nil {
				return nil, err
			}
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
