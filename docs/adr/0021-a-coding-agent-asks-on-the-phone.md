# 0021. A coding agent on the Mac asks for its permission on the phone through its official hook

Status: Accepted
Date: 2026-12-24
Ticket: #246
Supersedes: none
Amends: 0011, 0020

## Context

A coding agent on the Mac stops when it needs a permission. A person who is not at the Mac finds out late.

Claude Code has an official hook with the name `PermissionRequest`. It runs when the agent is about to ask for a permission. The hook gets the tool, its input and the folder as JSON. It can answer `allow` or `deny`.

The documentation of the hook gives these facts:

- No output with exit code 0 is no decision. The agent then uses its normal prompt.
- A timeout, a crash or a missing file of the hook allows nothing.
- The answer can also change the command or save a rule. Vetro uses neither.

An allowed command has all rights of the user account on the Mac.

## Decisions

### D1. Vetro supports one agent and one kind of tool, and it is off at first

The first version supports commands in the shell of Claude Code. The owner turns it on in the settings of the Mac. The Mac shows the exact text that it adds to the settings file of the agent, before it writes the file. The owner can choose another folder for that file. Turn Off takes the text out again.

### D2. A small helper of Vetro for Mac is the hook, and it talks to the app through a socket of the user

The helper is in the app bundle with the same signature. It reads the request, sends the complete command and the folder to the app, and waits. It drops the path of the conversation, the environment and all other fields. A command with an unknown field, or with the wish to leave the sandbox of the agent, goes to no phone. The agent then asks at the Mac.

The socket is in a folder that only the user can open. The app accepts a connection only from the same user. One connection carries one request. A closed connection ends the request on the phone.

The helper prints one of three fixed texts or nothing. It never prints a text that came through the socket.

### D3. The phone shows the complete command and its folder before Approve works

`ProtocolFeatureSet` gets bit 27 (`agentCommands`). The subject of ADR 0020 gets kind 2 with the folder and the command.

A command has 16 KiB and 400 lines at most. The Mac does not cut a longer command. It gives no decision, so the agent asks at the Mac.

The phone shows control characters and characters that change the direction of the text as visible marks. It shows each line from left to right. Approve works after the end of the last line was on the screen. Deny works at once.

> Amended 2026-12-26: for `#246`, the phone waits for the end of all of the text, and not only of the command. ADR 0020 D4 has this rule for each approval. A row of the command ends only after a space, so no option breaks.

### D4. Only an approval gives `allow`, and an open question that ends gives `deny`

| End on the phone | Answer to the agent |
|---|---|
| Approved | `allow` for this one request |
| Denied | `deny` |
| No answer in 120 seconds, or the connection to the phone ended | `deny` |
| Nobody was asked: no phone, View-Only, another open request, too many requests, a pause | no decision, so the agent asks at the Mac |
| The owner turned the function off, or closed Vetro | no decision, so the agent asks at the Mac |

The action of the Mac is the delivery of the answer. "Approved" on the phone never says that the command ran.

### D5. Refusals in a row make the next request wait

After 3 refusals in a row, the Mac sends no request of an agent to the phone for 10 minutes. A question with no answer in time counts as a refusal. The agent asks at the Mac in that time. The owner can end the pause in the settings.

## Domain and effects

Terms. Host, Client, Session, Approval, Agent Request

```domain
context Protocol
agg  AgentCommand @ Sources/CoreProtocol/AgentCommand.swift: AgentCommand
inv  AG1 AgentCommand: only an approval of the complete command gives allow
inv  AG2 AgentCommand: a denial, no answer in time or a lost phone gives deny
inv  AG3 AgentCommand: with nobody asked, the agent asks at the Mac
cap  AgentSettings [fs-write] @ apps/HostMac/Agent/HostAgentHookFiles.swift: write(write)
step turnOn : (AgentHookSettings, HelperPath) -> Eff<never, AgentHookSettingsProblem, AgentHookSettings>
step turnOff : AgentHookSettings -> Eff<never, AgentHookSettingsProblem, AgentHookSettings>
law  L1 AG1 only an approval gives allow  check: tla AgentPermission.OnlyAnApprovalAllows
law  L2 AG1 no allow for an unread command or after Turn Off  check: tla AgentPermission.NoAllowUnreadOrTurnedOff
law  L3 AG2 a refusal stays a refusal  check: tla AgentPermission.ARefusalStaysARefusal
law  L4 AG3 turnOff after turnOn gives the same file when its containers hold a value  check: prop agent-settings-undo
rung R4
```

## Consequences

- The hook waits up to 150 seconds. The app always ends the request before that.
- Another program of the same user can start the helper with a false request. It gets an answer only for itself. The phone says that a coding agent asks.
- Software with the rights of the user can already run each command, so the socket gives it no new right.
- When Vetro for Mac is closed or deleted, the agent asks at the Mac as before.
- When the owner moves the app, the settings of the Mac say that the file names another copy.
- The audit log has the kind and the result of a request, and never the command or the folder.

## Alternatives considered

- An HTTP hook. Rejected because it needs a fixed port, and another program can take the port of a closed app and answer `allow`.
- Send only the first lines of a long command. Rejected because a person then approves a text that they did not see.
- Hide parts that look like a secret. Rejected because no rule finds each secret, and the person must see what runs.
- Remember an approval for the same command. Rejected because the ticket excludes a rule that allows more than one request.
- Give no decision when the phone does not answer. Rejected because the agent then asks a second time for a request that a person can still see on the phone.
