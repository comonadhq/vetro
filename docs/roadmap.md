# What comes after version 1.0

This page lists the functions that version 1.0 does not give to a person. Some have no code yet, and some are ready and off.
No function here has a date. The issue of a function opens again when its work starts.

## New places to use Vetro

| Function | Issue |
|---|---|
| Lock, sleep and wake a Mac from an Apple Watch | #170 |
| See the Mac screen on an Apple Watch | #171 |
| Control a Mac from a browser | #20 |
| Keep Mac windows in separate iPad windows | #263 |
| Read the text of a Mac window as large phone text | #256 |

## More ways to connect

| Function | Issue |
|---|---|
| An encrypted relay for people with no Tailscale and no tunnel | #18 |
| An own VPN or private address as a route | #172 |
| Wake a Mac from outside the home network | #173 |
| The Mac ends a direct Session that lost its phone | #286 |

## Functions that are ready and off

The code and the tests of these functions are in the repository. The release builds do not show them to a person.

| Function | Issue | What is missing |
|---|---|---|
| Wake a sleeping Mac on the same network, also from Siri and Shortcuts | #103 | The permission of Apple to send a message to each device of the local network |
| Ask on the Mac hears a person through an open Vetro on the iPhone | #248 | A person must try it on real devices, with rows M1 to M6 of [the walk](reference/first-day-device-walk.md). It comes after version 1.0 also when they pass |
| All windows go to the device, and the Mac screens show the same picture (Only This Display) | #242 | A report on a real Mac, with row X2 of the walk |
| The screens of the Mac are black during a Session (Black Screens) | #167 | A report on a real Mac, with row X3 of the walk |

Row X2 or X3 can pass before the iPhone app goes to Apple. When the notes for App Review then name the function, version 1.0 gets it. Its line here goes away.

## Functions that need more work first

| Function | Issue | State in version 1.0 |
|---|---|---|
| Each Mac app hears the iPhone as a microphone | #248 | It needs an audio plug-in on the Mac. [ADR 0029](adr/0029-phone-microphone.md) has the decision |
| An alert when a followed job ends or asks while Vetro is closed, and the end of a job that shows no progress | #245 | Follow works while Vetro is open on the phone. The Mac must read a window with no Session first, and that needs a decision |
| Codex and OpenCode ask on the phone before they run a command, as Claude Code does | none | The steps in Connect an Assistant are for Ask only. Codex asks mostly to leave its sandbox, and its request does not say so. The phone must show this first, and [ADR 0021](adr/0021-a-coding-agent-asks-on-the-phone.md) needs a new decision |
| A Session goes on with a closed lid | #249 | Only [a probe](reference/b22-s3-dark-screen-and-lid-probe.md) exists |
| A figure and a limit for the battery use of a long Session | #62 | Only [the method of the measurement](reference/b16-s1-energy-method.md) exists |
| The secrets of the Mac app move to the Data Protection Keychain | #142 | No record moves. [ADR 0018](adr/0018-host-secrets-move-to-the-data-protection-keychain.md) has the plan |

## Functions that came into version 1.0

The closed issues of these two functions also point to this page. Both functions are in version 1.0 now.

| Function | Issue | Where the rules are |
|---|---|---|
| An alert on the phone when Vetro is closed | #199 | [Approval alerts](reference/approval-alert-contract.md) |
| A password prompt of macOS gets its answer from the phone | #200 | [Prompts of macOS](reference/mac-prompt-contract.md) |
