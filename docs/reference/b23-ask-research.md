# B23 Ask, the Local Mac Assistant

This document holds the research for `docs/plans/vetro-v1/B23.md`.
It tells what a local Mac assistant can do and which parts Vetro builds. It also gives the safety rules for control from a phone, and the license duties.
Date of the research: 2026-12-23.

## Answer

Vetro can build this function in the Host and join it with the Client.
Most of the value needs no AI. The part that needs AI can use the model that macOS already has.
The approval must be new, because the present open-source design protects itself with a physical click at the Mac.

## Source and license

The research read one open-source project, `PycKamil/skyfall` at commit `d4016ac`. It is a local macOS assistant with the MIT license, copyright 2026 Kamil Pyć.
Nobody ran its code. The table shows what each license asks.

| Part | License | Vetro uses it | Duty |
|---|---|---|---|
| Ideas and methods of the project | Not protected as ideas | Yes | None by law. Vetro gives credit |
| Swift code, prompts, word lists and tests of the project | MIT | No copy planned | Keep the copyright line and the full MIT text with each adapted part |
| Built-in Apple model | Apple developer agreement | Yes | Follow the use rules, keep the guardrails, and do not train a model with its output |
| Gemma 4 E2B and its fine-tune | Apache-2.0 | No | Notice and a statement of changes, if a later plan ships it |
| Parakeet speech model | CC-BY-4.0 | No | Credit, if a later plan ships it |

Rules for the work:

- Write the specification first, then new Swift code. Do not translate a file line by line.
- Do not call the result clean room, because the author of the plan read the source.
- Add the credit to `apps/HostMac/Resources/ThirdPartyNotices.json` in the same pull request as the first code that follows the project. `scripts/package-host-notices.py` has no category for such an entry today.
- Do not use the name, the icon or the model name of the project in the app.
- Do not use them in the store text or in an identifier.
- A film company holds a trademark with the same word.
- Do not take the voice session file. Its header names one more MIT project that the notices of the source do not list.
- Say in the app that an AI finds the steps. EU rules can ask for this, and counsel must confirm it.
- Ask the owner of the Mac for consent before the first screen read. The present permission text names only taps and keys.
- Ask counsel before the release about the AI rules, the privacy text for screen reading, and liability for a wrong action.

This page is a reading of the texts. It is not legal advice.

## What works without AI

| Function | Method |
|---|---|
| Run a menu command | Read the closed menus through Accessibility, and press the item without opening the menu |
| Open or change an app | Match the name with the installed apps |
| Scroll, tabs, back, find, save, copy | A table of key commands |
| Click a control by its exact name | Find one control with that name on the screen |
| Set a switch | Read its state first, and click only when it differs |

These parts work on macOS 26. The author of the project reports that 51 of 52 full tasks needed the model at least one time.
So this layer serves commands. It does not serve free sentences.
The Client already has keys for copy, paste, undo, save, find and tabs. Thus menu search and a click by name come first.

## Measurements on one Mac

The Mac is an M5 Max with 128 GB and macOS 27.3. Each script only read data, and it clicked nothing.

| Measurement | Result |
|---|---|
| Read all menu commands, 6 open apps | 311 to 459 commands in 220 to 351 ms |
| Name the control at a point, 216 points | Median 0.4 ms, maximum 31 ms |
| Apple model, answer is a number from the list, 48 requests | 34 correct |
| Apple model, answer is a real control name, 48 requests | 41 correct, 7 wrong, median 0.9 s |
| Same method, two answers must agree, 48 requests | 37 correct, 1 wrong, 9 questions to the person, 1 refusal |
| An order to the assistant on the screen, 8 requests | 8 correct |
| A web link with the same words as the request, 8 requests | 4 correct, 3 wrong, 1 question to the person |

Limits of these numbers:

- The 48 requests are our own. They use 8 sample screens of the studied project, with about 10 to 40 controls each. One person wrote them and saw the misses during the work.
- 1 wrong answer in 48 can hide a true rate of about 10 percent. The result does not permit a step with no approval.
- The scripts are not in the repository. `B23/S2` writes the lasting test.
- The Apple model changes with the chip and the macOS version. An M1 Mac and macOS 26 have a smaller model.
- The one refusal was an Italian request for bold text. The guardrail of Apple called it unsafe.

## Safety when a phone controls the assistant

| Danger | Rule |
|---|---|
| Text on the screen gives an order to the model | The model only selects a control. It never writes text, keys or links, and it never approves |
| A web page copies the words of the request | The phone says that the target is a part of a web page. The controls of the app come first |
| Another window covers the target | The Host refuses, because the person did not see it |
| The Host reads only a part of a large window | The Host tells the phone and asks. A name can look unique when it is not |
| The model selects a wrong control | The phone shows the step, the app and a frame on the target before anything happens |
| The screen changes after the approval | The Host finds the target again. A difference makes a new question |
| Somebody takes the open phone, or iPhone Mirroring shows it on the Mac | A fresh Face ID or Touch ID starts a task. The Host cannot prove Face ID, so the never list also holds then |
| The finger and the assistant act at the same time | The finger wins, and the task pauses |
| The connection ends in the middle | The task ends in 2 seconds or less. The Wi-Fi and Tailscale routes need a new check for this. A step with no answer shows as unknown, and the Host does not do it again |
| View-only, locked Mac, Secure Input or a macOS prompt | The task ends |

A tap on the Mac picture cannot be the approval. Vetro sends that tap as a normal click, so other software sees it as a click of a person at the Mac.

Five faults that the studied project found and corrected become tests:

- "No" was read as yes.
- A click happened after Stop.
- "Close this tab" closed the app.
- Two chat apps were not in the list of apps that send with Return.
- "Stop." with a full stop did not stop the task.

## Where it goes in Vetro

- A pure module holds the task state, the step rules and the approval. It imports no user interface and no capture code.
- A macOS module holds the Accessibility reader. `#251` builds it, and `#260`, `#250` and `#245` use it.
- The Host searches the menus and returns only the matches. Some menus hold the browser history and bookmarks of the person.
- Each press goes through the gate of `Sources/InputEngine/InputEngine.swift`, and `formal/HostInputSafety.tla` covers it.
- The Client has one field for menu search, Vetro functions (`#262`) and Ask. A text field takes the focus from the Mac picture today, so the Client needs one more focus state. Dictation types what you say, and Ask does what you say.
- The messages need numbers. ADR 0011 must reserve feature bits 13 to 24 and tags 51 to 90 in place of 13 to 20 and 51 to 70.

## What stays different from other tools

- The approval is on a second device, with Face ID at the start of the task.
- A person can hold a finger on a thing in the picture and ask about it.
- It accepts free sentences for each app that has Accessibility names. Voice Control on the Mac clicks by name, but it needs exact commands and a voice at the Mac.
- It works on macOS 26, with no internet, and in languages that Siri on the Mac does not have. The approved model decides the final list of languages.
