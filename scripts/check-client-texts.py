#!/usr/bin/env python3
# [control:client-text-keys]
from __future__ import annotations

import json
import re
import sys
from collections.abc import Iterable
from dataclasses import dataclass, field
from pathlib import Path

APP = Path(__file__).resolve().parent.parent / "apps/ClientApple"
SHARED = APP.parent / "Shared"
APP_CATALOG = "Localizable.xcstrings"
WIDGET_CATALOG = "Widgets/Localizable.xcstrings"
PHRASE_CATALOG = "AppShortcuts.xcstrings"
WORD_LINE_CATALOG = "Microphone/WordLine.xcstrings"
WORD_LINE_TEXTS = "MicrophoneTexts.swift"
SKIPPED_FOLDERS = {"ScreenFixtures": "The sample screens are only in a Debug build."}
EXCEPTIONS = {"V": "Voice Control: the short name of the controls is the same letter in each language."}

TEXT_TYPES = {
    "LocalizedStringResource",
    "LocalizedStringKey",
    "IntentDialog",
    "DisplayRepresentation",
    "TypeDisplayRepresentation",
}
SYSTEM_CALLS = {
    "#0": """
        Text Button Label Toggle Picker TextField SecureField Stepper Section LabeledContent Link ShareLink Menu
        NavigationLink ProgressView DisclosureGroup GroupBox Tab Gauge ContentUnavailableView LocalizedStringResource
        LocalizedStringKey IntentDescription IntentDialog navigationTitle navigationSubtitle alert confirmationDialog
        accessibilityLabel accessibilityValue accessibilityHint accessibilityInputLabels help SharePreview
        configurationDisplayName description displayName
    """,
    "localized": "String AttributedString",
    "named": "accessibilityAction",
    "prompt": "searchable",
    "title": "Parameter DisplayRepresentation",
    "subtitle": "DisplayRepresentation",
    "name": "TypeDisplayRepresentation",
    "dialog": "result",
    "shortTitle": "AppShortcut",
    "phrases": "AppShortcut",
}
PLANTED = """
struct PlantedRow: View {
    let title: LocalizedStringResource
    var note: LocalizedStringResource {
        isOn ? "Missing 1" : "Missing 2"
    }
    init(line: LocalizedStringResource, symbol: String) {}
    init(count: Int) {
        self.init(line: "Missing 3 of \\(count)", symbol: "plain")
    }
}
enum PlantedStep {
    case wait(LocalizedStringResource, String)
    func word(for name: String) -> LocalizedStringResource {
        let other = name == "plain" ? "plain" : name
        switch other {
        case "plain":
            return "Missing 4"
        case let word where word.isEmpty:
            return \"\"\"
            Missing 5 \\
            in two rows
            \"\"\"
        default: return "\\(word): \\(String(localized: "Missing 6")) 100%"
        }
    }
}
func planted() {
    store.note = isOn ? "Missing 7" : nil
    show(PlantedStep.wait("Missing 8", "plain"))
    Button("Missing 9", role: .cancel) { print("plain") }
        .accessibilityIdentifier("plain")
    Text(verbatim: "plain")
    #if DEBUG
        Text("plain")
    #endif
}
struct PlantedNames {
    static let cases: [PlantedStep: DisplayRepresentation] = [.wait: "Missing 10"]
    var body: some View {
        Text("Missing 11, \\(Int(share * 100))% of \\(rows.count)")
            .accessibilityInputLabels(["Missing 12"])
        Text("Found \\(rows.count) of \\(String(name)) in \\(place)")
    }
}
"""
PLANTED_KEYS = ["Missing 11, %lld%% of %@", "Found %lld of %@ in %@"]
GAP, NUMBER, WORD = "\0", "\1", "\2"
MARKS = str.maketrans({GAP: "%@", NUMBER: "%lld", WORD: "%@"})
ANY_MARK = str.maketrans({NUMBER: GAP, WORD: GAP})
TOKEN = re.compile(r"\s+|//[^\n]*|[A-Za-z_`$@#][\w`]*|\d[\w.]*|==|!=|->|\?\?|&&|\|\||\.\.[.<]|.", re.S)
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:\.\d+)?(?:@|l{0,2}[diu]|l?f)|\$\{\w+\}")
LETTER = re.compile(r"[^\W\d_]")
OPEN = {"(": ")", "[": "]", "{": "}"}
OPERATORS = {"?", ":", "??", "=", ",", ".", "+", "&&", "||", "==", "!=", "->", "else"}
OPENERS = OPERATORS | {"in", "return"}
TYPE_WORDS = {"struct", "class", "enum", "actor", "extension"}


@dataclass
class Token:
    text: str
    line: int
    literal: str | None = None
    items: list["Token"] = field(default_factory=list)

    @property
    def is_name(self) -> bool:
        return self.literal is None and re.match(r"[A-Za-z_`@#$]", self.text) is not None


def mark_of(value: list[Token]) -> str:
    words = [token.text for token in value]
    if len(words) == 2 and words[1] == "(" and words[0] in {"String", "Int"}:
        return WORD if words[0] == "String" else NUMBER
    is_number = words[-2:] == [".", "count"] or words[-2:-1] == ["??"] and words[-1].isdigit()
    return NUMBER if is_number else GAP


def read_literal(source: str, start: int, line: int) -> tuple[Token, list[Token], int]:
    quote = '"""' if source.startswith('"""', start) else '"'
    at = start + len(quote)
    text, inner = "", []
    while not source.startswith(quote, at):
        if source.startswith("\\(", at):
            group, at = read_tokens(source, at + 2, line + source.count("\n", start, at), ")")
            text += mark_of(group)
            inner += group
        elif source[at] == "\\":
            escape = {"n": "\n", "t": "\t", '"': '"', "\\": "\\", "\n": "\\\n"}
            code = re.match(r"\\u\{(\w+)\}", source[at:])
            text += chr(int(code[1], 16)) if code else escape.get(source[at + 1], source[at + 1])
            at += len(code[0]) if code else 2
        else:
            text += source[at]
            at += 1
    if quote == '"""':
        lines = text.split("\n")
        indent = len(lines[-1])
        text = "\n".join(row[indent:] for row in lines[1:-1]).replace("\\\n", "")
    return Token('"', line, literal=text), inner, at + len(quote)


def read_tokens(source: str, at: int = 0, line: int = 1, end: str = "") -> tuple[list[Token], int]:
    tokens: list[Token] = []
    while at < len(source):
        if source[at] == '"':
            literal, literal.items, after = read_literal(source, at, line)
            tokens.append(literal)
            line += source.count("\n", at, after)
            at = after
            continue
        if source.startswith("/*", at):
            after = source.index("*/", at) + 2
            line += source.count("\n", at, after)
            at = after
            continue
        text = TOKEN.match(source, at)[0]
        at += len(text)
        if text == end:
            return tokens, at
        if text in OPEN:
            items, after = read_tokens(source, at, line, OPEN[text])
            tokens.append(Token(text, line, items=items))
            line += source.count("\n", at, after)
            at = after
        elif not text.isspace() and not text.startswith("//"):
            tokens.append(Token(text, line))
        line += text.count("\n")
    return tokens, at


def release_code(source: str) -> str:
    rows, open_blocks = [], []
    for row in source.split("\n"):
        word = row.strip()
        if word.startswith("#if "):
            open_blocks.append(word in {"#if DEBUG", "#if os(macOS)"})
        elif word == "#endif":
            open_blocks.pop()
        elif word.startswith("#else"):
            open_blocks[-1] = False
        rows.append("" if word.startswith("#") or any(open_blocks) else row)
    return "\n".join(rows)


def split(tokens: list[Token], mark: str = ",") -> list[list[Token]]:
    parts: list[list[Token]] = [[]]
    for token in tokens:
        if token.text == mark and token.literal is None:
            parts.append([])
        else:
            parts[-1].append(token)
    return [part for part in parts if part]


def holds_text(tokens: list[Token]) -> bool:
    if not tokens:
        return False
    if tokens[0].text in OPEN:
        return any(holds_text(part) for part in split(tokens[0].items, ":"))
    return tokens[0].text in TEXT_TYPES


def argument(at: int, tokens: list[Token]) -> tuple[str, list[Token]]:
    if len(tokens) > 1 and tokens[0].is_name and tokens[1].text == ":":
        return tokens[0].text, tokens[2:]
    return f"#{at}", tokens


def statement(tokens: list[Token], start: int) -> list[Token]:
    end = start
    while end < len(tokens):
        if end > start and tokens[end].line > last_line(tokens[end - 1]):
            if tokens[end - 1].text not in OPENERS and tokens[end].text not in OPERATORS:
                break
        end += 1
    return tokens[start:end]


def last_line(token: Token) -> int:
    return max([token.line, *(last_line(item) for item in token.items)]) + (token.literal or "").count("\n")


@dataclass
class Slots:
    calls: dict[str, set[str]] = field(default_factory=dict)
    plain_labels: set[str] = field(default_factory=set)
    names: set[str] = field(default_factory=set)

    def add(self, call: str, label: str) -> None:
        self.calls.setdefault(call, set()).add(label)

    def takes_text(self, call: str, label: str) -> bool:
        if call == "init":
            return label not in self.plain_labels and any(label in labels for labels in self.calls.values())
        return label in self.calls.get(call, set())


def system_slots() -> Slots:
    slots = Slots()
    for label, calls in SYSTEM_CALLS.items():
        for call in calls.split():
            slots.add(call, label)
    return slots


def type_name(tokens: list[Token], at: int) -> str:
    start = at - 1
    while start >= 0 and tokens[start].text not in TYPE_WORDS and tokens[start].text not in OPEN:
        start -= 1
    if start < 0 or tokens[start].text not in TYPE_WORDS:
        return ""
    header = statement(tokens[start + 1:at], 0)
    names = [header[0].text]
    while len(header) > 2 * len(names) and header[2 * len(names) - 1].text == ".":
        names.append(header[2 * len(names)].text)
    return names[-1]


def note_parameters(call: str, tokens: list[Token], slots: Slots) -> None:
    for at, parameter in enumerate(split(tokens)):
        names = [token for token in parameter if token.text != "@ViewBuilder"]
        colon = next((place for place, token in enumerate(names) if token.text == ":"), None)
        label = f"#{at}" if colon is None or names[0].text == "_" else names[0].text
        if holds_text(names if colon is None else names[colon + 1:]):
            slots.add(call, label)
        else:
            slots.plain_labels.add(label)


def note_declarations(tokens: list[Token], owner: str, slots: Slots) -> None:
    for at, token in enumerate(tokens):
        rest = tokens[at + 1:]
        if token.text == "{" and type_name(tokens, at):
            note_declarations(token.items, type_name(tokens, at), slots)
        elif token.text in {"let", "var"} and len(rest) > 2 and rest[1].text == ":":
            if holds_text(rest[2:]):
                slots.names.add(rest[0].text)
                slots.add(owner, rest[0].text)
            else:
                slots.plain_labels.add(rest[0].text)
        elif token.text in {"func", "case"}:
            group = next((item for item in rest[1:6] if item.text == "("), None)
            if group and (token.text == "func" or rest[1] is group):
                note_parameters(rest[0].text, group.items, slots)
        elif token.text == "init" and (at == 0 or tokens[at - 1].text != "."):
            group = next((item for item in rest[:4] if item.text == "("), None)
            if group:
                note_parameters(owner, group.items, slots)


def is_call(callee: Token | None) -> bool:
    return callee is not None and (callee.is_name or callee.text in {"(", "[", "?", ">"})


def values(tokens: list[Token]) -> list[Token]:
    found: list[Token] = []
    at = 0
    while at < len(tokens):
        token = tokens[at]
        before = tokens[at - 1] if at else None
        after = tokens[at + 1].text if at + 1 < len(tokens) else ""
        if token.is_name and token.text == "case":
            at = next((end for end in range(at, len(tokens)) if tokens[end].text == ":"), at) + 1
            continue
        if token.is_name and token.text in {"let", "var"} and not (before and before.text in {"if", "guard", ","}):
            at += len(statement(tokens, at))
            continue
        if token.literal is not None:
            compared = before is not None and before.text in {"==", "!="} or after in {"==", "!="}
            if not compared and not (before and before.text == "=" and at > 1):
                found.append(token)
        elif token.text == "{" or token.text in OPEN and not is_call(before):
            found += values(token.items)
        at += 1
    return found


def texts(tokens: list[Token], owner: str, slots: Slots) -> list[tuple[Token, bool]]:
    found: list[tuple[Token, bool]] = []
    for at, token in enumerate(tokens):
        before = tokens[at - 1] if at else None
        if token.text == "(" and before and before.is_name:
            is_own = [item.text for item in tokens[max(0, at - 3):at]] == ["self", ".", "init"]
            call = owner if is_own else before.text.lstrip("@")
            for place, part in enumerate(split(token.items)):
                label, value = argument(place, part)
                if slots.takes_text(call, label):
                    found += [(literal, label == "phrases") for literal in values(value)]
        is_local = at > 1 and tokens[at - 2].text in {"let", "var"}
        if token.text == "=" and before and (
            before.text in slots.names and not is_local or holds_text(declared_type(tokens, at))
        ):
            found += [(literal, False) for literal in values(statement(tokens, at + 1))]
        if token.text == "{" and holds_text(declared_type(tokens, at)):
            found += [(literal, False) for literal in values(token.items)]
        found += texts(token.items, token.text == "{" and type_name(tokens, at) or owner, slots)
    return found


def declared_type(tokens: list[Token], at: int) -> list[Token]:
    start = at - 1
    while start >= 0 and tokens[start].line == tokens[at].line and (
        tokens[start].is_name or tokens[start].text in {"?", ".", "["}
    ):
        if start > 0 and tokens[start - 1].text in {":", "->"}:
            return tokens[start:at]
        start -= 1
    return []


def code_key(literal: str) -> str:
    return literal.replace("%", "%%") if {GAP, NUMBER, WORD} & set(literal) else literal


def with_marks(keys: Iterable[str]) -> set[str]:
    return {PLACEHOLDER.sub(lambda mark: WORD if mark[0][-1] in "@}" else NUMBER, key) for key in keys}


def catalog_keys(name: str) -> set[str]:
    return with_marks(json.loads((APP / name).read_text(encoding="utf-8"))["strings"])


def has_key(text: str, keys: set[str]) -> bool:
    if GAP not in text:
        return text in keys
    return any(has_key(text.replace(GAP, mark, 1), keys) for mark in (NUMBER, WORD))


def catalogs_of(path: Path, is_phrase: bool) -> list[str]:
    if is_phrase:
        return [PHRASE_CATALOG]
    if path.name == WORD_LINE_TEXTS:
        return [WORD_LINE_CATALOG]
    folders = {"Widgets": [WIDGET_CATALOG], "WidgetShared": [APP_CATALOG, WIDGET_CATALOG]}
    return folders.get(path.parts[0], [APP_CATALOG])


@dataclass
class Found:
    path: Path
    line: int
    text: str
    catalogs: list[str]


def all_literals(tokens: list[Token]) -> list[Token]:
    own = [token for token in tokens if token.literal is not None]
    return own + [literal for token in tokens for literal in all_literals(token.items)]


def read_code(sources: dict[Path, str]) -> tuple[list[Found], set[str]]:
    slots = system_slots()
    files = {path: read_tokens(release_code(source))[0] for path, source in sources.items()}
    for tokens in files.values():
        note_declarations(tokens, "", slots)
    found = [
        Found(path, literal.line, code_key(literal.literal), catalogs_of(path, is_phrase))
        for path, tokens in files.items()
        for literal, is_phrase in texts(tokens, "", slots)
        if LETTER.search(literal.literal)
    ]
    return found, {code_key(literal.literal) for tokens in files.values() for literal in all_literals(tokens)}


def missing_keys(found: list[Found], catalogs: dict[str, set[str]]) -> list[str]:
    problems = {
        (str(item.path), item.line, catalog, item.text.translate(MARKS))
        for item in found
        for catalog in item.catalogs
        if not has_key(item.text, catalogs[catalog]) and item.text not in EXCEPTIONS
    }
    return [f"{path}:{line}: not in {catalog}: {text!r}" for path, line, catalog, text in sorted(problems)]


def blind_spots(catalogs: dict[str, set[str]], found: list[Found], literals: set[str]) -> list[str]:
    planted = missing_keys(read_code({Path("UI/Planted.swift"): PLANTED})[0], {APP_CATALOG: with_marks(PLANTED_KEYS)})
    numbers = sorted(int(number) for line in planted for number in re.findall(r"Missing (\d+)", line))
    is_exact = numbers == list(range(1, 13)) and not any(re.search("plain|Found", line) for line in planted)
    shown = {item.text.translate(ANY_MARK) for item in found}
    keys = {key.translate(ANY_MARK) for names in catalogs.values() for key in names}
    unseen = keys & {text.translate(ANY_MARK) for text in literals} - shown
    return ([] if is_exact else [f"This check does not find the planted texts: {planted}"]) + [
        f"This check does not see where the code shows {text.translate(MARKS)!r}"
        for text in sorted(unseen)
        if LETTER.search(text)
    ]


def main() -> int:
    paths = [path.relative_to(APP) for path in APP.rglob("*.swift")]
    sources = {path: (APP / path).read_text(encoding="utf-8") for path in paths if path.parts[0] not in SKIPPED_FOLDERS}
    sources |= {
        Path("Shared") / path.relative_to(SHARED): path.read_text(encoding="utf-8") for path in SHARED.rglob("*.swift")
    }
    catalogs = {name: catalog_keys(name) for name in (APP_CATALOG, WIDGET_CATALOG, PHRASE_CATALOG, WORD_LINE_CATALOG)}
    found, literals = read_code(sources)
    problems = blind_spots(catalogs, found, literals) + missing_keys(found, catalogs)
    print("\n".join(problems) or f"Each of the {len(found)} texts in {len(sources)} files has its key.")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
