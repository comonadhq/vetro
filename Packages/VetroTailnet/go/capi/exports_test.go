package main

import (
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"testing"
)

var (
	exportLine        = regexp.MustCompile(`(?m)^//export (\w+)$`)
	headerDeclaration = regexp.MustCompile(`(?m)^\w[^/\n]*?\b(VetroTailnet\w+)\(`)
	swiftText         = regexp.MustCompile(`"(?:\\.|[^"\\\n])*"|//[^\n]*`)
	swiftDeclaration  = regexp.MustCompile(`(private |fileprivate )?(?:static )?(?:(struct|func|var) (\w+)|(init)\b)[^{}=]*\{`)
	swiftUse          = regexp.MustCompile(`\.(\w+)|(\w+)\(|[(,]\s*(\w+)\s*\)`)
)

type swiftMember struct {
	name      string
	isPrivate bool
	uses      []string
}

func bodyFrom(text string) string {
	depth := 1
	for at, letter := range text {
		switch letter {
		case '{':
			depth++
		case '}':
			depth--
		}
		if depth == 0 {
			return text[:at]
		}
	}
	return text
}

func swiftMembers(t *testing.T, folder string) []swiftMember {
	t.Helper()
	files, err := filepath.Glob(filepath.Join("..", "..", "Sources", folder, "*.swift"))
	if err != nil || len(files) == 0 {
		t.Fatalf("no Swift files in %s: %v", folder, err)
	}
	var members []swiftMember
	for _, file := range files {
		data, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		text := swiftText.ReplaceAllString(string(data), "")
		typeName := ""
		for _, at := range swiftDeclaration.FindAllStringSubmatchIndex(text, -1) {
			name := typeName
			if at[6] >= 0 {
				name = text[at[6]:at[7]]
			}
			if at[4] >= 0 && text[at[4]:at[5]] == "struct" {
				typeName = name
				continue
			}
			members = append(members, swiftMember{
				name:      name,
				isPrivate: at[2] >= 0,
				uses:      namesOf(swiftUse, bodyFrom(text[at[1]:])),
			})
		}
	}
	return members
}

func namesOf(pattern *regexp.Regexp, text string) []string {
	var names []string
	for _, match := range pattern.FindAllStringSubmatch(text, -1) {
		names = append(names, strings.Join(match[1:], ""))
	}
	slices.Sort(names)
	return slices.Compact(names)
}

func usedNames(driver, wrapper []swiftMember) map[string]bool {
	used := map[string]bool{}
	for _, member := range driver {
		if !member.isPrivate {
			used[member.name] = true
			for _, name := range member.uses {
				used[name] = true
			}
		}
	}
	for before := -1; before != len(used); {
		before = len(used)
		for _, member := range slices.Concat(driver, wrapper) {
			if used[member.name] {
				for _, name := range member.uses {
					used[name] = true
				}
			}
		}
	}
	return used
}

// [control:ci-library-exports]
func TestTheAppsUseEachExportedFunction(t *testing.T) {
	source, err := os.ReadFile("capi.go")
	if err != nil {
		t.Fatal(err)
	}
	header, err := os.ReadFile(filepath.Join("..", "..", "headers", "VetroTailnetGo.h"))
	if err != nil {
		t.Fatal(err)
	}
	exported := namesOf(exportLine, string(source))
	if declared := namesOf(headerDeclaration, string(header)); !slices.Equal(exported, declared) {
		t.Fatalf("capi.go exports %v, but the header declares %v", exported, declared)
	}
	used := usedNames(swiftMembers(t, "TailnetLive"), swiftMembers(t, "VetroTailnet"))
	for _, name := range exported {
		if !used[name] {
			t.Errorf("no app uses %s", name)
		}
	}
}
