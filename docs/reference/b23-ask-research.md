# B23 Ask, the Local Mac Assistant

This document holds the research for `docs/plans/vetro-v1/B23.md`.
It tells what a local Mac assistant can do and which parts Vetro builds. It also gives the safety rules for control from a phone, and the license duties.
Date of the research: 2026-12-23.

## Scope of the research

The first study on 23 December examined existing work on local Mac assistants. It informed the plan for Ask. The original measurements below used sample screens. They give no measure of performance on a personal Mac.

Vetro uses its own screen reader, approval desk and input checks. The developer build adds two optional ways to match controls. It keeps the default from the reviewed version. Exact names need no model.

## Dependencies and permissions

- The Mac owner turns on Ask before the first read. A paired device asks for one step after a biometric check.
- Apple Intelligence uses the system model and its safeguards. Vetro uses the result only to identify a control.
- The optional model runs in the Mac app. Its runtime has an MIT license. The weights have an Apache 2.0 license. The app downloads the weights only at the request of the owner.
- The Mac keeps all existing notices and includes the runtime license in its list of licenses.
- Before distribution, review the consent text, privacy policy and model terms with counsel. A wrong suggestion can still lead to a wrong approval.

## What works without AI

| Function | Method |
|---|---|
| Run a menu command | Read the closed menus through Accessibility, and press the item without opening the menu |
| Open or change an app | Match the name with the installed apps |
| Scroll, tabs, back, find, save, copy | A table of key commands |
| Click a control by its exact name | Find one control with that name on the screen |
| Set a switch | Read its state first, and click only when it differs |

The Client already has keys for copy, paste, undo, save, find and tabs. Menu search and Ask serve separate tasks. Use menu search for a menu item. Use Ask for a control in the front window.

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

- The 48 requests are our own. They use 8 sample screens, with about 10 to 40 controls each. One person wrote them and saw the misses during the work.
- 1 wrong answer in 48 can hide a true rate of about 10 percent. The result does not permit a step with no approval.
- The scripts are not in the repository. `B23/S2` writes the lasting test.
- The Apple model changes with the chip and the macOS version. An M1 Mac and macOS 26 have a smaller model.
- The one refusal was an Italian request for bold text. The guardrail of Apple called it unsafe.

## Checks on 27 December 2026

The development build used the same 100 sample requests for both options. Each run used `AskFinder` and the names on the sample screens. The test never pressed a control.

| Model | Correct | Wrong | Left to the person | Median time per request |
|---|---:|---:|---:|---:|
| Apple Intelligence | 55 | 6 | 39 | 2.64 s |
| Qwen3 4B Q4_K_M | 59 | 0 | 41 | 0.69 s |

A correct result includes a correct answer that no control fits. The last group includes lists of choices and requests with no answer. For Qwen, 26 of those 41 lists or requests included the expected control.

We used these examples to select the model. They give no independent estimate of its error rate. Both options need a test on new requests and on real apps. The person must still select each suggested action and approve it.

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

The early research identified five cases for tests.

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
- Commands has a separate page for a task. It keeps draft text and speech results out of menu search.
- The phone keeps any later steps in memory. Each step uses a fresh request ID, a new check and the current window. A prior approval cannot start a new request.

See the [Ask contract](ask-contract.md) for the controls, checks and open limits.
