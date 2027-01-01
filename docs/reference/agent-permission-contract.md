# Agent Permission Contract

This document gives the rules for a coding agent on the Mac that asks for the permission to run a command.
`docs/adr/0021-a-coding-agent-asks-on-the-phone.md` holds the decisions. `approval-contract.md` holds the rules of each approval.

## Parts

- `apps/HostAgentHook/main.swift` is the helper `Contents/Helpers/VetroAsk`. Claude Code starts it as its `PermissionRequest` hook.
- `Sources/AgentHook` holds the request of the hook, the answers, the socket and the editor of the settings file.
- `HostSessionController+AgentHook.swift` turns the function on and off, and it asks the phone through `HostApprovalDesk`.
- `Sources/CoreProtocol/AgentCommand.swift` holds the limits. `ShownText` gives the marks for characters that a person cannot see.

## Mac

- The function is off at first. The setup shows the exact text and the file before it writes. The owner can choose another folder.
- The editor changes only its own entry, byte for byte. When it takes the entry out, it also takes out a list or an object that is then empty. A file that Vetro made stays as an empty object. It refuses a file that is not plain JSON, and a file with a repeated key.
- The entry has an empty `args` list. With `args`, Claude Code starts the helper with no shell, so a path with spaces needs no quotes. Quotes would be a part of the path, and the start would fail.
- The own hook can be in one group with a hook of the person. Vetro then takes out only its own hook, and the group stays.
- When the usual file is not plain JSON, the page has the button for another folder.
- The write keeps the mode of the file and follows a link. It stops when the file changed after the preview.
- The helper gets 150 seconds from the agent. The app ends each question after 120 seconds.
- The app keeps 4 connections at most. One more gets no decision at once.
- The socket is in the folder that macOS gives each user (`_CS_DARWIN_USER_DIR`). Its path is short, also for a long home folder. Only the user can open its folder.
- A second copy of the app does not take the socket of the first copy.
- The entry also names the Monitor tool, because an `allow` for its commands has no effect without that name. Vetro gives no decision for this tool.
- A command that leaves the sandbox of the agent, and a command with a field that Vetro does not know, get no decision.
- Turn Off, the end of the app and its update end each open question. The agent then asks at the Mac.
- When Turn Off cannot change the file, Vetro stops, keeps the name of the file and says that the entry is still there.
- The page says "On" only while the app answers. Try Again starts it after the reason is gone.
- The delivery of the answer is the action of the approval. When the agent stopped before it, the phone gets the end `withdrawn`.
- 3 refusals in a row pause the questions for 10 minutes. An approval sets the count back to 0.

## Phone

- The strip says only "Run a command". The panel shows the folder and each line of the command.
- A space shows as a dim `·`, a line break as `↵` and a tab as `⇥`. Each other hidden character shows as its number, such as `⟨U+202E⟩`.
- A sign that is not in ASCII, such as `“`, is orange and has a line below it. A rare letter that looks like a sign of the shell shows in the same way. A sign that Vetro uses for a mark shows as its number.
- The phone adds no hyphen at the end of a row. It shows a line of more than 1000 characters in pieces.
- VoiceOver speaks the text of the command with all its signs, and a space stays a space.
- Each line has a fixed direction from left to right, also in a text with Arabic or Hebrew letters.
- A row ends only after a space. A word breaks only when it is longer than a row. The view adds the signs for this, and `ShownText` does not know them. So a hidden sign of the sender still shows.
- Approve works after the end of the text was on the screen, as for each approval. A short command needs no scroll.
- After an end with no approval, the phone never says that nothing happened. A person can answer on the Mac too.

## Limits

- Vetro does not know what a command does. A letter of another alphabet that looks like a different letter has no mark. The same holds for a few letters of living scripts that look like a sign.
- Vetro sees only commands of the Bash tool. Other tools of the agent ask at the Mac.
- An agent with another settings folder needs that folder in the setup.
- With no open Session, a request reaches a phone only when alerts are on in both apps. The Mac then waits 60 seconds for a phone (`approval-alert-contract.md`).
- When no phone connects in that time, the agent gets no decision and asks at the Mac.
- Nobody tested the hook with a live session of the agent yet. Rows R3 and R4 of `first-day-device-walk.md` do this.

## Acceptance criteria

- Given the request of a command, then it keeps its bytes, its limits and bit 27 [criterion:AGENT-1].
- Given the input of the hook, then only the folder and the command go on, and only an approval allows [criterion:AGENT-2].
- Given the socket, then only the same user gets an answer, one time, and a closed app gives no decision [criterion:AGENT-3].
- Given a settings file, then Vetro adds the entry that it showed, takes it out again, and leaves an unclear file alone [criterion:AGENT-4].
- Given a question on the phone, then only an approval allows, and an open question that ends refuses [criterion:AGENT-5].
- Given 3 refusals in a row, then the phone gets no question for 10 minutes or until the owner ends the pause [criterion:AGENT-6].
- Given a command on the phone, then a person sees the folder, each line and each hidden character before Approve works [criterion:AGENT-7].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| AGENT-1 | `agent-command-wire`, `agent-command-limits`, `agent-command-feature` | `Tests/CoreProtocolTests/AgentCommandTests.swift` |
| AGENT-2 | `agent-request-fields`, `agent-request-rights`, `agent-answer-output` | `Tests/AgentHookTests/AgentHookRequestTests.swift` |
| AGENT-3 | `agent-link-answer`, `agent-link-closed`, `agent-link-gone`, `agent-link-place`, `agent-link-private`, `agent-link-places`, `agent-link-stop`, `agent-link-taken` | `Tests/AgentHookTests/AgentHookServerTests.swift` |
| AGENT-4 | `agent-settings-undo`, `agent-settings-empty`, `agent-settings-own-text`, `agent-settings-tools`, `agent-settings-add`, `agent-settings-moved`, `agent-settings-foreign`, `agent-settings-refused` | `Tests/AgentHookTests/AgentHookSettingsTests.swift` |
| AGENT-4 | `host-agent-change`, `host-agent-replace`, `host-agent-old-problem`, `host-agent-entry-left`, `host-agent-mixed-group`, `host-agent-other-folder`, `host-agent-alerts`, `host-agent-file`, `host-agent-stale`, `host-agent-restart`, `host-agent-no-folder` | `apps/HostMacTests/HostAgentHookSettingsTests.swift` |
| AGENT-5 | `host-agent-allow`, `host-agent-deny`, `host-agent-no-decision`, `host-agent-gone`, `host-agent-off`, `host-agent-quit` | `apps/HostMacTests/HostAgentHookTests.swift` |
| AGENT-6 | `host-agent-pause` | `apps/HostMacTests/HostAgentHookTests.swift` |
| AGENT-6 | `host-agent-pause-time` | `apps/HostMacTests/HostAgentHookSettingsTests.swift` |
| AGENT-7 | `agent-hidden-marks`, `agent-unusual-signs`, `agent-long-line` | `Tests/CoreProtocolTests/AgentCommandTests.swift` |
| AGENT-7 | `approval-read-first` | `Tests/CoreProtocolTests/ApprovalInboxTests.swift` |
| AGENT-7 | `approval-command-end`, `approval-command-low-screen`, `approval-command-text`, `approval-command-rows`, `approval-command-strip`, `approval-command-ended` | `apps/ClientAppleTests/ApprovalPanelTests.swift` |
| AGENT-7 | `approval-command-words`, `approval-command-long-word`, `approval-command-signs` | `apps/ClientAppleTests/ApprovalExactLineTests.swift` |

## Formal model

`formal/AgentPermission.tla` has three requests of an agent, a phone that comes and goes, and a pause after two refusals. It has these rules:

- Only an approval allows.
- No unread command and no command after Turn Off gets `allow`.
- A refusal stays a refusal.
- The phone gets no question in a pause.
- Each hook gets an end.
