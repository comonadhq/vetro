#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import subprocess
import sys

SELF_MODULE_PATH = "github.com/comonadhq/vetro/tailnet"
CLOUDFLARED_APACHE2_REFERENCE_MODULE = "github.com/google/btree"
VALID_CATEGORIES = frozenset(
    {"app", "specification", "method", "goRuntime", "goModule", "swiftPackage", "optionalTool", "optionalModel"}
)


def normalize_text(text: str) -> str:
    lines = [line.rstrip(" \t") for line in text.replace("\r\n", "\n").split("\n")]
    return "\n".join(lines).strip()


def is_legal_file_name(name: str) -> bool:
    lower = name.lower()
    if lower.endswith(".go") or lower.endswith(".tmpl"):
        return False
    return any(lower.startswith(prefix) for prefix in ("license", "copying", "notice", "patent"))


def parse_go_mod(go_mod_path: str) -> tuple[str, dict[str, str]]:
    out = subprocess.check_output(["go", "mod", "edit", "-json", go_mod_path], text=True)
    parsed = json.loads(out)
    go_version = parsed.get("Go", "")
    if not go_version:
        raise ValueError(f"go directive missing in {go_mod_path}")

    exact_replaces: dict[tuple[str, str], dict[str, str]] = {}
    wildcard_replaces: dict[str, dict[str, str]] = {}
    for rep in parsed.get("Replace") or []:
        old = rep["Old"]
        new = rep["New"]
        if old.get("Version"):
            exact_replaces[(old["Path"], old["Version"])] = new
        else:
            wildcard_replaces[old["Path"]] = new

    versions_by_path: dict[str, set[str]] = {}
    for req in parsed.get("Require") or []:
        path = req.get("Path", "")
        version = req.get("Version", "")
        if not path or path == SELF_MODULE_PATH:
            continue
        rep = exact_replaces.get((path, version)) or wildcard_replaces.get(path)
        if rep:
            eff_path = rep.get("Path", "")
            eff_ver = rep.get("Version") or version
            if not eff_path or eff_path == SELF_MODULE_PATH:
                continue
        else:
            eff_path = path
            eff_ver = version
        versions_by_path.setdefault(eff_path, set()).add(eff_ver)

    resolved: dict[str, str] = {}
    for path, versions in sorted(versions_by_path.items()):
        if len(versions) > 1:
            raise ValueError(f"effective go.mod module {path!r} resolves to multiple versions: {sorted(versions)}")
        resolved[path] = next(iter(versions))
    return go_version, resolved


def list_linked_darwin_go_modules(go_root: str) -> dict[str, dict[str, object]]:
    with open(os.path.join(go_root, "build-tags"), encoding="utf-8") as f:
        tags = f.read().strip()

    modules: dict[str, dict[str, object]] = {}
    decoder = json.JSONDecoder()
    env = dict(os.environ, GOOS="darwin", GOARCH="arm64", CGO_ENABLED="1")
    out = subprocess.check_output(
        ["go", "list", "-tags", tags, "-deps", "-json", "./capi"],
        cwd=go_root,
        env=env,
        text=True,
    )
    idx = 0
    length = len(out)
    while idx < length:
        while idx < length and out[idx].isspace():
            idx += 1
        if idx >= length:
            break
        pkg, idx = decoder.raw_decode(out, idx)
        mod = pkg.get("Module")
        if not mod:
            continue
        if mod.get("Replace"):
            rep = mod["Replace"]
            mod = {
                "Path": rep.get("Path") or mod.get("Path", ""),
                "Version": rep.get("Version") or mod.get("Version", ""),
                "Dir": rep.get("Dir") or mod.get("Dir", ""),
            }
        path = mod.get("Path", "")
        if not path or path == SELF_MODULE_PATH:
            continue
        info = modules.get(path)
        if info is None:
            info = {"version": mod.get("Version", ""), "dir": mod.get("Dir", ""), "pkgDirs": set()}
            modules[path] = info
        elif info["version"] != mod.get("Version", ""):
            raise ValueError(f"darwin Go module {path!r} resolved to conflicting versions")
        if pkg.get("Dir"):
            info["pkgDirs"].add(pkg["Dir"])
    return modules


def collect_module_legal_files(info: dict[str, object]) -> list[str]:
    mod_dir = str(info["dir"])
    if not mod_dir:
        return []
    found: set[str] = set()
    dirs_to_scan = [mod_dir] + list(info["pkgDirs"])
    for start_dir in dirs_to_scan:
        cur = str(start_dir)
        while cur and cur.startswith(mod_dir):
            for name in os.listdir(cur):
                full_path = os.path.join(cur, name)
                if os.path.isfile(full_path) and is_legal_file_name(name):
                    found.add(full_path)
            if cur == mod_dir:
                break
            parent = os.path.dirname(cur)
            if parent == cur:
                break
            cur = parent
    return sorted(found)


def resolve_sparkle_version(repo_root: str, app_bundle: str) -> str:
    with open(os.path.join(repo_root, "project.yml"), encoding="utf-8") as f:
        project_yaml = f.read()
    match = re.search(
        r"^\s+Sparkle:\s*\n(?:\s+url:\s*\S+\s*\n)\s+exactVersion:\s*([^\s#]+)",
        project_yaml,
        re.M,
    )
    if not match:
        raise ValueError("Sparkle exactVersion missing in project.yml")
    project_version = match.group(1).strip("\"'")

    with open(os.path.join(repo_root, "Config", "Package.resolved"), encoding="utf-8") as f:
        resolved = json.load(f)
    resolved_version = next(
        (
            pin.get("state", {}).get("version", "")
            for pin in resolved.get("pins", [])
            if str(pin.get("identity", "")).lower() == "sparkle"
        ),
        "",
    )
    if not resolved_version or project_version != resolved_version:
        raise ValueError(f"Sparkle version mismatch: project.yml={project_version!r}, resolved={resolved_version!r}")

    sparkle_plist = os.path.join(app_bundle, "Contents", "Frameworks", "Sparkle.framework", "Resources", "Info.plist")
    if not os.path.isfile(sparkle_plist):
        raise ValueError(f"Embedded Sparkle.framework Info.plist missing at {sparkle_plist}")
    with open(sparkle_plist, "rb") as f:
        embedded_version = plistlib.load(f).get("CFBundleShortVersionString", "")
    if embedded_version != resolved_version:
        raise ValueError(
            f"Embedded Sparkle.framework version {embedded_version!r} != pinned {resolved_version!r}"
        )
    return resolved_version


def find_sparkle_license(derived_data: str) -> str | None:
    if not derived_data or not os.path.isdir(derived_data):
        return None
    matches: list[str] = []
    for root, _, files in os.walk(derived_data):
        if root.endswith(os.path.join("artifacts", "sparkle", "Sparkle")) and "LICENSE" in files:
            matches.append(os.path.join(root, "LICENSE"))
    if not matches:
        return None
    matches.sort()
    with open(matches[0], encoding="utf-8") as f:
        content = f.read()
    for extra in matches[1:]:
        with open(extra, encoding="utf-8") as f:
            if normalize_text(f.read()) != normalize_text(content):
                raise ValueError(f"Conflicting upstream Sparkle LICENSE files found: {matches}")
    return content


def find_cloudflared_license(linked_infos: dict[str, dict[str, object]], explicit_path: str | None) -> str | None:
    if explicit_path:
        if not os.path.isfile(explicit_path):
            return None
        with open(explicit_path, encoding="utf-8") as f:
            return f.read()
    ref_info = linked_infos.get(CLOUDFLARED_APACHE2_REFERENCE_MODULE)
    if not ref_info or not ref_info.get("dir"):
        return None
    ref_path = os.path.join(str(ref_info["dir"]), "LICENSE")
    if not os.path.isfile(ref_path):
        return None
    with open(ref_path, encoding="utf-8") as f:
        return f.read()


def resolve_cloudflared_version(repo_root: str) -> str:
    provider_path = os.path.join(repo_root, "Sources", "NetworkAdapters", "CloudflaredBinaryProvider.swift")
    with open(provider_path, encoding="utf-8") as f:
        match = re.search(r'return Self\(version:\s*"([^"]+)"', f.read())
    if not match:
        raise ValueError(f"Pinned cloudflared version missing in {provider_path}")
    return match.group(1)


def read_go_toolchain_file(goroot: str, file_name: str) -> str:
    for candidate in (os.path.join(goroot, file_name), os.path.join(os.path.dirname(goroot), file_name)):
        if os.path.isfile(candidate):
            with open(candidate, encoding="utf-8") as f:
                return f.read()
    raise ValueError(f"Go toolchain {file_name} not found under {goroot}")


def load_client_noise_reference(repo_root: str) -> tuple[str, str]:
    client_path = os.path.join(repo_root, "apps", "ClientApple", "Resources", "ThirdPartyNotices.json")
    if not os.path.isfile(client_path):
        raise ValueError(f"Reference Client notices missing at {client_path}")
    with open(client_path, encoding="utf-8") as f:
        client_catalog = json.load(f, object_pairs_hook=reject_duplicate_json_keys)
    matches = [
        entry
        for entry in client_catalog.get("entries") or []
        if isinstance(entry, dict) and entry.get("id") == "noise-protocol"
    ]
    if len(matches) != 1:
        raise ValueError(f"Expected 1 noise-protocol reference entry in {client_path}, found {len(matches)}")
    version = str(matches[0].get("version", "")).strip()
    license_text = normalize_text(str(matches[0].get("licenseText", "")))
    if not version or not license_text:
        raise ValueError(f"Reference noise-protocol entry in {client_path} is empty")
    return version, license_text


def is_nonempty_str(value: object) -> bool:
    return isinstance(value, str) and bool(value.strip())


def audit_catalog(
    catalog: dict,
    repo_root: str,
    app_bundle: str,
    derived_data: str,
    cloudflared_license_path: str | None = None,
) -> list[str]:
    if not isinstance(catalog, dict):
        return ["catalog root must be a JSON object"]

    violations: list[str] = []
    schema_version = catalog.get("schemaVersion")
    if isinstance(schema_version, bool) or schema_version != 1:
        violations.append(f"schemaVersion = {schema_version!r}, want 1")

    go_root = os.path.join(repo_root, "Packages", "VetroTailnet", "go")
    go_version, go_mod_modules = parse_go_mod(os.path.join(go_root, "go.mod"))
    linked_infos = list_linked_darwin_go_modules(go_root)
    if "github.com/tailscale/web-client-prebuilt" in linked_infos:
        violations.append("web-client-prebuilt must stay excluded from macOS builds")
    if not isinstance(catalog.get("goVersion"), str) or catalog.get("goVersion") != go_version:
        violations.append(f"goVersion = {catalog.get('goVersion')!r}, want {go_version!r}")

    entries = catalog.get("entries")
    if not isinstance(entries, list) or not entries:
        return ["entries must be a non-empty list"]

    seen_ids: set[str] = set()
    by_id: dict[str, dict] = {}
    go_module_entries: dict[str, dict] = {}
    entries_by_category: dict[str, list[dict]] = {cat: [] for cat in VALID_CATEGORIES}

    for entry in entries:
        if not isinstance(entry, dict):
            violations.append("non-object notice entry")
            continue
        raw_id = entry.get("id")
        if not is_nonempty_str(raw_id):
            violations.append("entry has missing or non-string id")
            continue
        entry_id = raw_id.strip()
        if entry_id in seen_ids:
            violations.append(f"duplicate entry id {entry_id!r}")
        seen_ids.add(entry_id)
        by_id[entry_id] = entry
        for field in ("name", "version", "license", "notice", "licenseText"):
            if not is_nonempty_str(entry.get(field)):
                violations.append(f"entry {entry_id!r} missing required string {field}")
        if "sourceModule" in entry and entry["sourceModule"] is not None:
            if not is_nonempty_str(entry["sourceModule"]):
                violations.append(f"entry {entry_id!r} has invalid sourceModule")
        category = entry.get("category")
        if not isinstance(category, str) or category not in VALID_CATEGORIES:
            violations.append(f"entry {entry_id!r} has invalid category {category!r}")
            continue
        entries_by_category[category].append(entry)
        if category == "goModule":
            mod = entry.get("sourceModule")
            if not is_nonempty_str(mod):
                violations.append(f"goModule entry {entry_id!r} missing sourceModule")
            elif mod in go_module_entries:
                violations.append(f"duplicate goModule notice for {mod!r}")
            else:
                go_module_entries[mod] = entry

    expected_singleton_ids = {
        "app": "vetro-for-mac",
        "specification": "noise-protocol",
        "method": "local-assistant-methods",
        "goRuntime": "go-runtime",
        "optionalTool": "cloudflared",
        "optionalModel": "qwen3-4b-gguf",
    }
    for cat, expected_id in sorted(expected_singleton_ids.items()):
        cat_ids = [str(item.get("id", "")).strip() for item in entries_by_category[cat]]
        if cat_ids != [expected_id]:
            violations.append(f"category {cat!r} entries = {cat_ids!r}, want [{expected_id!r}]")

    packages = sorted(str(item.get("id", "")) for item in entries_by_category["swiftPackage"])
    if packages != ["llama", "sparkle", "whisper"]:
        violations.append(f"swiftPackage entries = {packages!r}, want llama, sparkle and whisper")
    manifest = os.path.join(repo_root, "Packages", "VetroLocalModel", "Package.swift")
    with open(manifest, encoding="utf-8") as source:
        pins = source.read()
    for runtime in ("llama", "whisper"):
        local = by_id.get(runtime, {})
        module = f"ggml-org/{runtime}.cpp"
        version = re.search(re.escape(module) + r"/releases/download/(b[0-9]+)/", pins)
        if not version or local.get("version") != version.group(1) or local.get("sourceModule") != module:
            violations.append(f"{runtime} notice must match the pinned runtime")
        if not os.path.isfile(os.path.join(app_bundle, "Contents", "Frameworks", f"{runtime}.framework", runtime)):
            violations.append(f"embedded {runtime}.framework missing")

    runtime_entries = entries_by_category["goRuntime"]
    if len(runtime_entries) == 1:
        rt = runtime_entries[0]
        if rt.get("version") != go_version:
            violations.append(f"goRuntime version = {rt.get('version')!r}, want {go_version!r}")
        goroot = subprocess.check_output(["go", "env", "GOROOT"], text=True).strip()
        norm_rt = normalize_text(str(rt.get("licenseText", "")))
        for file_name in ("LICENSE", "PATENTS"):
            if normalize_text(read_go_toolchain_file(goroot, file_name)) not in norm_rt:
                violations.append(f"go-runtime notice omits verbatim Go toolchain {file_name}")

    unlinked_go: set[str] = set()
    raw_unlinked_go = catalog.get("unlinkedGoModules")
    if not isinstance(raw_unlinked_go, list):
        violations.append("unlinkedGoModules must be a JSON array")
    else:
        for mod in raw_unlinked_go:
            if not is_nonempty_str(mod):
                violations.append(f"invalid unlinkedGoModules element {mod!r}")
                continue
            if mod in unlinked_go:
                violations.append(f"duplicate unlinkedGoModules entry {mod!r}")
            unlinked_go.add(mod)

    for mod, info in sorted(linked_infos.items()):
        want_version = str(info["version"])
        entry = go_module_entries.get(mod)
        if entry is None:
            violations.append(f"linked macOS Go module {mod!r} ({want_version}) has no notice")
            continue
        if entry.get("version") != want_version:
            violations.append(f"goModule {mod!r} version = {entry.get('version')!r}, want {want_version!r}")
        if mod in unlinked_go:
            violations.append(f"linked macOS Go module {mod!r} is also listed in unlinkedGoModules")
        norm_bundled = normalize_text(str(entry.get("licenseText", "")))
        legal_files = collect_module_legal_files(info)
        if not legal_files:
            violations.append(f"linked macOS Go module {mod!r} has no upstream legal file on disk")
        for legal_path in legal_files:
            with open(legal_path, encoding="utf-8") as f:
                if normalize_text(f.read()) not in norm_bundled:
                    rel = os.path.relpath(legal_path, str(info["dir"]))
                    violations.append(f"notice for {mod!r} omits verbatim text from {rel}")

    for mod in sorted(go_module_entries):
        if mod not in linked_infos:
            violations.append(f"goModule notice {mod!r} is not linked into the macOS build")

    for mod in sorted(go_mod_modules):
        is_linked = mod in go_module_entries
        is_unlinked = mod in unlinked_go
        if not is_linked and not is_unlinked:
            violations.append(f"go.mod module {mod!r} is neither noticed nor marked unlinked")
        if is_linked and is_unlinked:
            violations.append(f"go.mod module {mod!r} is both noticed and marked unlinked")

    for mod in sorted(unlinked_go):
        if mod not in go_mod_modules:
            violations.append(f"unlinkedGoModules entry {mod!r} is absent from go.mod")

    raw_unlinked_swift = catalog.get("unlinkedSwiftPackages")
    if not isinstance(raw_unlinked_swift, list):
        violations.append("unlinkedSwiftPackages must be a JSON array")
    elif raw_unlinked_swift:
        violations.append(f"Host unlinkedSwiftPackages must be empty, got {raw_unlinked_swift!r}")

    with open(os.path.join(repo_root, "LICENSE"), encoding="utf-8") as f:
        repo_license = normalize_text(f.read())
    app_entry = by_id.get("vetro-for-mac")
    if not app_entry or app_entry.get("category") != "app":
        violations.append("missing vetro-for-mac app entry")
    elif normalize_text(str(app_entry.get("licenseText", ""))) != repo_license:
        violations.append("vetro-for-mac notice does not match verbatim repository LICENSE")

    noise_ref_version, noise_ref_text = load_client_noise_reference(repo_root)
    spec_entry = by_id.get("noise-protocol")
    if not spec_entry or spec_entry.get("category") != "specification":
        violations.append("missing noise-protocol specification entry")
    else:
        if spec_entry.get("version") != noise_ref_version:
            violations.append(f"noise-protocol version = {spec_entry.get('version')!r}, want {noise_ref_version!r}")
        if normalize_text(str(spec_entry.get("licenseText", ""))) != noise_ref_text:
            violations.append("noise-protocol licenseText does not match reference specification notice")

    sparkle_version = resolve_sparkle_version(repo_root, app_bundle)
    sparkle_entry = by_id.get("sparkle")
    if not sparkle_entry or sparkle_entry.get("category") != "swiftPackage":
        violations.append("missing Sparkle swiftPackage entry")
    else:
        if str(sparkle_entry.get("sourceModule", "")).lower() != "sparkle":
            violations.append("sparkle entry missing sourceModule 'sparkle'")
        if sparkle_entry.get("version") != sparkle_version:
            violations.append(f"sparkle version = {sparkle_entry.get('version')!r}, want {sparkle_version!r}")
        sparkle_text = normalize_text(str(sparkle_entry.get("licenseText", "")))
        upstream_sparkle = find_sparkle_license(derived_data)
        if upstream_sparkle is None or not normalize_text(upstream_sparkle):
            violations.append("upstream Sparkle LICENSE reference missing under --derived-data")
        elif sparkle_text != normalize_text(upstream_sparkle):
            violations.append("sparkle licenseText does not match verbatim upstream Sparkle LICENSE")

    cloudflared_version = resolve_cloudflared_version(repo_root)
    cf_entry = by_id.get("cloudflared")
    if not cf_entry or cf_entry.get("category") != "optionalTool":
        violations.append("missing optional cloudflared entry")
    else:
        if cf_entry.get("sourceModule") != "github.com/cloudflare/cloudflared":
            violations.append("cloudflared entry missing sourceModule 'github.com/cloudflare/cloudflared'")
        if cf_entry.get("version") != cloudflared_version:
            violations.append(f"cloudflared version = {cf_entry.get('version')!r}, want {cloudflared_version!r}")
        if "optional" not in str(cf_entry.get("notice", "")).lower():
            violations.append("cloudflared notice must describe optional on-demand download")
        cf_text = normalize_text(str(cf_entry.get("licenseText", "")))
        upstream_cf = find_cloudflared_license(linked_infos, cloudflared_license_path)
        if upstream_cf is None or not normalize_text(upstream_cf):
            violations.append("upstream cloudflared Apache-2.0 LICENSE reference missing")
        elif cf_text != normalize_text(upstream_cf):
            violations.append("cloudflared licenseText does not match verbatim upstream Apache-2.0 LICENSE")

    return sorted(violations)


def render_plain_text(catalog: dict) -> str:
    sections = [
        "Vetro for Mac - Open-Source and Third-Party Notices",
        f"Go toolchain: {catalog.get('goVersion', '')}",
        "",
    ]
    for entry in catalog["entries"]:
        name = str(entry["name"]).strip()
        version = str(entry["version"]).strip()
        lic = str(entry["license"]).strip()
        text = str(entry["licenseText"]).strip()
        sections.append("=" * 72)
        sections.append(f"{name} ({version}) - {lic}")
        source_module = entry.get("sourceModule")
        if source_module and source_module != "std":
            sections.append(f"Module: {source_module}")
        notice = str(entry.get("notice", "")).strip()
        if notice and notice != source_module:
            sections.append(f"Notice: {notice}")
        sections.append("-" * 72)
        sections.append(text)
        sections.append("")
    return "\n".join(sections)


def reject_duplicate_json_keys(pairs: list[tuple[str, object]]) -> dict[str, object]:
    result: dict[str, object] = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON object key {key!r}")
        result[key] = value
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", required=True)
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--derived-data", required=True)
    parser.add_argument("--cloudflared-license", default="")
    args = parser.parse_args()

    notices_json = os.path.join(args.app, "Contents", "Resources", "ThirdPartyNotices.json")
    notices_txt = os.path.join(args.app, "Contents", "Resources", "THIRD-PARTY-NOTICES.txt")
    if not os.path.isfile(notices_json):
        print(f"Expected ThirdPartyNotices.json inside {args.app}/Contents/Resources", file=sys.stderr)
        return 1

    try:
        with open(notices_json, encoding="utf-8") as f:
            catalog = json.load(f, object_pairs_hook=reject_duplicate_json_keys)
    except Exception as exc:
        print(f"Failed to decode {notices_json}: {exc}", file=sys.stderr)
        return 1

    try:
        violations = audit_catalog(
            catalog,
            args.repo_root,
            args.app,
            args.derived_data,
            args.cloudflared_license or None,
        )
    except Exception as exc:
        print(f"Host notice audit error: {exc}", file=sys.stderr)
        return 1

    if violations:
        print("Host third-party notice violations:\n" + "\n".join(violations), file=sys.stderr)
        return 1

    with open(notices_txt, "w", encoding="utf-8", newline="\n") as out:
        out.write(render_plain_text(catalog))
    return 0


if __name__ == "__main__":
    sys.exit(main())
