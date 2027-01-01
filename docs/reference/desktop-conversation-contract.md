# Desktop Conversation Contract

This document gives the rules for a conversation with Ask on the Mac. `docs/adr/0033-a-conversation-on-the-mac.md` holds the decisions. `ask-contract.md` holds the rules of each step.

## Use it

1. Open **Ask Vetro on This Mac** and click the microphone one time. Say “Open Notes”.
2. Check the card. It shows what Vetro understood, and your words below. Click **Do It** or press Return. In a different app, press ⌃⇧↩.
3. Say “put it on the left”. Approve the card, or say “no, the right side”.
4. Go on with “now open Calendar”, “the same for Safari” or “do that again”. Say “stop” to end the work.

You can also type each request in the bar. A typed request starts no microphone, and typing in the empty bar holds the microphone back.

## Parts

- `Sources/Commander` is pure. It holds the capabilities, the memory, the follow-ups, the skills and the plan of the command model.
- `SpokenEntry.swift` in `Sources/AskEngine` reads typing requests with no quotes. Mac and phone requests use it.
- `DesktopConversation.swift` connects the memory with the review. `DesktopHandsFree.swift` runs the microphone loop.
- `AskVetroIntent.swift` puts a request from Shortcuts or Spotlight in the bar. It starts no lookup and no microphone.
- `DesktopSkills.swift` keeps the skills of the person.

## Approvals

**Ask for Approval** in **Settings** → **Ask** has two choices. It starts at **Every step**.

With **Destructive steps only**, a step that Vetro knows and that the person can take back runs at once. `docs/adr/0033-a-conversation-on-the-mac.md` D9 has the list.

| Runs at once | Waits for the hand |
|---|---|
| Open or switch an app, move a window, put it back, scroll | Move files |
| A web address that the person said or typed | A web search, an address that carries words, and a link of a page |
| Back, Next Page and the other known buttons, a tab, a menu, a view of the Calendar app | Close, Cancel, a radio button and each button that Vetro does not know |
| A menu command with a known name, or a command of a built-in skill in its app | Each other menu command |
| A switch, and text at the end of a field in an app | Text in a web page, and a field with a guarded name |
| The keys of a calculation | All Clear before the calculation |

- Delete, Send, Pay and each other guarded word stay with the finger of the person in both choices.
- An open question of an app always waits. A plan of a model waits for one choice of the person. When a voice picks a control that a model suggests, the review card opens.
- Steps in a row go on only after a change that Vetro can see. A step with no visible change stops the row.
- “Stop”, Escape and the shortcut end the row and drop the words that wait for it. A step that already ran stays. “Put it back” returns the last window.
- While the person speaks, the row waits. Words that are no request let it go on.
- A request from a phone and a request from a connected tool keep one approval for each step. So does a request that another program or an unknown source started.
- With the microphone on, a voice nearby can start a step from the left column. The settings page says so before the change.
- `DesktopPreferences.Approval.promise` is the only text that says when Vetro asks. Each page of Ask uses it. The card of an open request uses the sentence that its lock allows (`DesktopAsk.promise(on:)`), so a request from a phone never promises more. No other text says that Vetro waits for each action.

`UnaskedStep.swift` in `Sources/AskEngine` holds the rule for controls and menus. `DesktopApproval.swift` holds the rule for the other steps.

## One card and one microphone

- One card shows one step one time: what Vetro understood in large text, your words in small text, **Do It** and **Change**. Later steps stand below with “Then”. At most one finished step stands above.
- The place of an app shows only when it is outside the folders for applications, because then it can help to see a false app.
- The microphone button is always at the same place, beside the menu of the bar. It is grey when it is off, blue while it starts and red while the microphone is open. Red has no other meaning.
- After each sentence, Vetro closes the microphone of the Mac and reads the words. The button is blue until the microphone is open again. A phone keeps its microphone open between two sentences and while you type, so the button then stays red until the phone closes it.
- The button turns only the microphone on and off. It never touches the card that waits. A click right after a sentence still takes that sentence. When the speech engine gives no answer, the microphone goes off 3 seconds after the click.
- The bar shows the live words and the level of the microphone. A right-click on the button opens the microphones.
- The card shows what one Escape and two do now. In the bar, one stops everything. In a different app, one pauses the step and two stop everything. For added text and for a step of a connected tool, one ends the step.
- While Vetro listens, the menu bar panel has the row **Vetro is listening** with **Stop**. Stop ends the microphone, the voice of Vetro and the open work. Before the microphone is open, the row is blue and says **Vetro is about to listen**.
- While a connected tool waits, an open microphone hears one more sentence, for example “stop”. Then it closes and the button is blue. The bar says “Answer the connected tool first”.
- A start of the microphone belongs to one talk and one microphone. When that talk stops before the microphone is open, the start opens nothing, also in the next talk of a phone.
- After a finished step, one click on the button starts the next dictation. Some cards take no spoken word: added text, moved files and a window that waits to go back. Such a card stays and says: “Finish this step, then talk.”
- “Click this” keeps its place and its checks also when you click the microphone button at once.

## The language that Vetro hears

- In English, the first example is “Open Notes”. It is one step with one yes.
- In a different language, one line says the limit: names of buttons, menus and switches work, and opening apps and moving windows needs English. The button **Switch to English** changes the language.
- The examples then use verbs of that language that Ask knows. `SpokenExamples` holds them, and a test finds a control with each one. A language with no such verb, for example Traditional Chinese, gets no example.

## Your yes

- The copper button is always **Do It**, at the same place. The title of the card says what it does.
- The button shows the key that works now: ↩ while the Ask bar has the keyboard, and ⌃⇧↩ from each other app.
- In the first 0.7 seconds of a card, the button fills from the left to the right. A click or a key does nothing in that time. The preview of files gets the same time after each search. With Reduce Motion, it changes one time.
- One press of Return approves one card, and only the card that was there at the press. A held key repeats and approves nothing. In a text field with the focus, Return stays with the field.
- When a voice says yes, the card says: “Almost. Vetro needs your hand for this.” The phone uses the same sentence.
- The last finished row has the button **Undo** for an app, a window, a scroll, a switch or added text. It opens the way back as a review. The key is ⌃⌥Z.
- The keys ⌃⌥Z, ⌃⌥W and ⌃⇧V are at the letter that the layout of the Mac shows. When the person changes the layout, the keys move with it (`DesktopShortcut.useLayout(_:on:)`). When ⌃⇧V moves while the person holds it to talk, Vetro closes the microphone as after a release.
- Undo stands only in the row of its own step. In a request with more than one step, it takes back the last step that ran. When that step has no way back, the row has no button, and ⌃⌥Z still offers the earlier step. After that, the row still has no button. A step of a connected tool gives no button to a different row. With **Only Point, Never Press**, there is no button.

## Where Vetro listens

`DesktopTarget` is one sum. It is ready with one app, or it is blocked with one reason. The bar, the card and the microphone read this one value.

| In front or on | The card says | Button |
|---|---|---|
| A terminal, System Settings or a password app | Vetro does not work in that app. Click another window, then talk | None |
| An app of the list **Skip These Apps** | You told Vetro to skip it | **Change…** |
| Accessibility is off, or off for this app | What Vetro needs | **Open Settings** |
| View-Only | View-Only is on, so Vetro changes nothing on this Mac | **Change…** |
| A password field or a locked Mac | Voice is off, and why | None |

- A protected or excluded app that comes to the front ends listening at once, also when nobody speaks. With no window in front, or with a question of macOS, listening waits.
- With **Hold to talk**, a lift before the microphone is open keeps it closed. A fold, **Hide Ask Vetro** and **Stop** do the same after each click.
- The microphone button is never grey without a reason. While the microphone is on, a click always turns it off.
- When Vetro itself is in front, a click brings the last usable app with a window forward and listens there. An app of the list **Skip These Apps**, and an app that Vetro may not control, stays where it is. With no such app, the card asks for a click on a window.
- The reason follows the window in front. When the window becomes usable, the card says “Ready.” with the button **Talk**. The microphone stays closed until that click.
- `ProtectedApps` stays as it is. No request runs in a protected app (ADR 0022 D4).

## When voice does not start

- Turning Ask on checks the speech language and starts the download of a missing file. The card shows the progress and **Cancel**. **Cancel** stops only the download of that card. The person can type in the meantime.
- After the download, the card says “Ready.” with the button **Talk**. Vetro never opens the microphone by itself after a download or an interruption.
- With the file present, **Turn On and Talk** listens at once, because the click asks for it.
- While macOS asks about the microphone, the card says “macOS asks for the microphone. Click Allow.” The window of that question does not end listening. Each later question of macOS does, also in the first sentence. After the answer, the window of the first question has 2 seconds to close (`MicrophonePrompt`). Vetro knows this question only by the process of macOS that shows it. A question of a different process ends listening at once. A person who holds the button can let go to click **Allow**. Vetro then listens as after a click.
- `DesktopVoiceFault` maps each `DictationBackendError` to one text with one button. A different language removes the fault of the old one.
- The setup names the key that the person chose. When another app uses the key, the offer stays, names that key and gives the other one.

| Failure | Button |
|---|---|
| The speech file of the language is missing, or its download failed | **Download** or **Try Again** |
| Vetro may not use the microphone | **Open Settings**, at the Microphone page of macOS |
| This Mac has no microphone. The text offers a locked iPhone, or Vetro on the iPhone in a build with `VETRO_WORD_LINE` | **Try Again**, or **Other Ways** |
| The microphone did not start | **Open Sound Settings** |
| Apple Speech does not know the language | **Download** for Whisper Base, or **Choose Language** |

**Settings** → **Permissions** has a row for the microphone, with its present state.

## When voice ends

The person ends voice with the microphone button, with “stop”, with **Stop** or with Escape. Each other end leaves one line (`DesktopVoiceEnd`).

| End | The card says |
|---|---|
| 45 quiet seconds | Vetro stopped listening after 45 quiet seconds |
| 15 seconds with no signal at all | Vetro hears nothing from that microphone. Is it muted? For an iPhone: lock it and keep it still |
| A locked Mac or a password field | What closed the microphone. Vetro forgets the conversation and the words. The button **Talk Again** comes when the Mac is open again or the field is gone |
| A new app in front in the middle or at the end of a sentence | The app changed. Say it again. The conversation goes on |
| A new app in front during dictation | You changed the app, so Vetro stopped listening |
| 2 minutes of dictation, or of waiting for “Hey Vetro” | The time is up. The words stay in the bar |
| Two times Escape | Stopped. Nothing more will run |
| A phone that is the microphone goes away | Its name, and that it stopped listening. **Use This Mac’s Microphone** opens the chosen microphone and changes no setting. When that one is an iPhone, **Use** names a microphone of this Mac, and it is the new choice. With no such microphone, there is no button |

- The line stays at a lock, because it holds no words of the person.
- VoiceOver reads each line when it comes.
- Between two sentences of one conversation, the card stays at “Listening”.

## Microphones

- The list has **Automatic** with the name of the device that macOS uses now, then the microphones of this Mac, then an iPhone. It follows Core Audio while it is open. A right-click on the microphone button opens the same list.
- When the chosen microphone is not here, the card names it. The buttons are **Use** with the name of the automatic one, and **Try Again**. **Use** opens only the microphone that it names. That microphone is the new choice, and not **Automatic**. So a later change of the microphone in macOS changes nothing. When the named one is gone too, the card names the next one, and no microphone opens. Vetro does not change by itself, because a different microphone can hear a different room.
- An iPhone is a microphone of the Mac through macOS. It must be locked, still and near, with the same Apple Account, Wi-Fi and Bluetooth, and with Personal Hotspot off. When a person unlocks it, macOS stops its sound ([Apple](https://support.apple.com/en-us/102546)).
- The iPhone stands on its side with its cameras toward the person, as Apple shows it.
- An open Vetro app can also be the microphone. `word-line-contract.md` has the rules.
- The row **For calls and other Mac apps** says that macOS gives the same iPhone to each app. The audio plug-in of ADR 0029 is not in version 1.0.

## Follow-ups

| You say | Vetro does |
|---|---|
| “put it on the left”, “center that” | Uses the app of the last step. It opens that app first when another app is in front |
| “no, the right side”, “actually Calendar” | Changes the wrong part of the open card or of the last step |
| “and then open Mail” during a review | Adds a step after the open one |
| “again”, “the same for Mail”, “what about Mail?” | Makes a new review of the last step. After you switch the app yourself, Vetro asks which app you mean. It never repeats typed text in another app |
| “switch back”, “undo that”, “put it back” | Offers the way back as a new review |
| “click it”, “turn it off”, “type Sam in it” | Uses the last control, switch or field, in its own app. After you switch the app yourself, Vetro asks for the field before it types |
| “the second one” | Selects a choice. The step still needs approval |

“No” with a pause keeps the microphone open for the rest. “That is wrong” gives a question and closes the card.

An unclear subject gives a question and no lookup. An app name with one wrong letter counts when it can mean only one app.

## Speech and pauses

- Speech recognition and the command model are two settings. Each works without the other.
- A pause of 360 ms ends a complete command. Other words get 1.1 seconds, and an unfinished sentence gets 2.1 seconds.
- “Stop” and “pause” act on the first steady words while a request is open. “Wait” and “hold on” also pause.
- When the words name one control or field in the front window, the short pause is sufficient. Vetro reads the names for this, and the final words decide.
- Speech adds a full stop. For a value with fewer than four words, Vetro leaves it out. Longer text stays as heard. One click adds or removes it.
- “Feel the location field” counts as “fill” only when the window has that exact field.
- **Use Names in the Front Window** starts off. It is in **Settings** → **Ask** → **Advanced** → **Voice**. With it, Apple Speech gets up to 40 names of controls, and Whisper gets the first 13. A name with a digit or a sign stays out, and so does each name from a web page.

## Skills

A skill file is JSON with up to 64 KB. **Settings** → **Ask** → **Advanced** → **Skills** shows each skill, its apps, its permissions and its phrases. The built-in skills cover Notes, Mail, Calendar, Finder, Preview, Safari and reference sites.

```json
{
  "format": 1, "id": "letters", "name": "Letters",
  "apps": { "com.example.letter": "Letter" },
  "permissions": ["app.open", "menu.run", "text.append"],
  "tasks": [{
    "id": "write", "title": "Write a letter", "say": ["start a letter saying {text}"],
    "steps": [
      { "do": "app.open", "app": "com.example.letter" },
      { "do": "menu.run", "name": { "en": "New Letter", "de": "Neuer Brief" } },
      { "do": "text.append", "text": "{text}", "field": "Body" }
    ]
  }]
}
```

| Permission | Step |
|---|---|
| `app.open` | Open or switch to an app of the file |
| `menu.run`, `control.press`, `control.switch` | Use one exact name |
| `text.append` | Add the words of the person to a field |
| `window.place`, `window.scroll`, `window.locate` | Move, scroll or point |
| `window.read` | Ask to read the visible text |
| `web.open` | Open an HTTPS address of a listed site. The site gets the words |

The identifier decides which app it is. The review shows the real name and the identifier of each app. **Add Skill** stays off when the file gives the name of a different app.

A name in a skill cannot hold words that start a second step, such as “then”. Vetro refuses such a file. A step of a skill keeps the apps and the permissions of that skill, also in a plan of the command model.

Vetro compares the action that waits for approval with the permissions, not only the words of the step. It does this again at the approval. A scroll, a read or a press that Vetro offers after a missed step also needs its permission. A step finds its exact name, or it ends. Vetro offers no near name, and no model offers a different control for it.

The key ⌃⌥W, the button and the typed words for the recording of a skill need a hand. Vetro refuses a program there, and the card says so. The button Discard needs no hand, because it saves nothing.

## Limits

- The follow-ups know English. Exact names, menus and the present commands work in the other languages.
- Vetro listens while it speaks, and it drops its own words. Nobody tested this with speakers in a room.
- macOS gives no name to a question. After the answer for the microphone, the same process of macOS can show a second question. Listening then ends only after the 2 seconds. No step runs while a question is open.
- The Mac cannot see if a skill does what its title says. The person looks at each step.
- When the person changes a step of a skill, that step becomes their own request, and it follows **Ask for Approval**. The steps that they leave as they are keep the limits of the skill.
- A misheard value can look correct. The person reads the exact text.
- The names in the Safari and Finder skills are English, except where the table of the skill has more.
- A paired phone uses its own dictation and its own approval. Nobody tested an iPhone as the microphone of the Mac with real devices.

## Coverage

| Function | State |
|---|---|
| Follow-ups, corrections, added steps, choices by voice | Tested with sample windows |
| Halt during a request | Tested with sample windows |
| Spoken typing, exact preview | Tested with sample windows and with real Accessibility |
| Whole tasks with several steps | Tested on one sample window with real Accessibility |
| Hands-free loop | Tested with a sample speech source and with generated speech |
| Skills: format, scope, digest | Tested. The menu names in Notes, Mail and Preview match the files of macOS 27.3 |
| Skills in the real apps | Not tested |
| Command model for several apps | Partial. See the measurements |
| A person who speaks in a room, headphones, echo | Not tested |
| VoiceOver and Switch Control approval | Not tested |
| Steps with no approval | Tested with sample windows, menus and apps |
| Drag, arbitrary keys, clipboard, background work | Not in this work |

## Acceptance criteria

- Given a follow-up at **Every step**, then the card shows its explicit words, and nothing runs before the hand [criterion:TALK-1].
- Given a voice, a model, a skill or another program, then there are 0 approvals. Another program starts and finishes 0 recordings of a skill [criterion:TALK-2].
- Given a halt, then the work ends with 0 later steps and 0 opposite proposals [criterion:TALK-3].
- Given spoken text, then it is one step with the exact text in the preview [criterion:TALK-4].
- Given a skill, then it uses only its apps and permissions, and a changed file does nothing [criterion:TALK-5].
- Given a lock, a password field, a Session or a closed bar, then the memory and the microphone end. A folded bar ends the microphone. While it is on, the bar shows on each Space [criterion:TALK-6].
- Given **Destructive steps only**, then a known step runs with no approval, and each other step waits for the hand [criterion:TALK-7].
- Given a phone or a connected tool, then each step waits for its approval in both choices [criterion:TALK-8].
- Given a lock, a password field or a Session, then each microphone of Vetro on this Mac closes in one second, also when nobody speaks. A calibration line ends after 10 seconds, and Stop always works [criterion:TALK-9].
- Given a click on the microphone in a place where Vetro cannot listen, then no microphone opens, and the card says the reason. It has one button when a person can change the reason in Vetro or in macOS. Given a fold, a close, a stop or a lift before the microphone is open, then it stays closed. Given a new layout that moves the key during a hold, then the microphone closes [criterion:TALK-10].
- Given a failure of speech or of the microphone, then the microphone closes, and the card shows one text and one button. Given Ask turned on with a missing speech file, then the download starts, and 0 microphones open before a click [criterion:TALK-11].
- Given an end of listening that the person did not ask for, then the card says why and offers one way back. Close, a new opening and a new request remove an old reason [criterion:TALK-12].
- Given a microphone that arrives or leaves, then the open list shows it. Given a lost choice, then Vetro keeps the choice and takes a different microphone only after a click [criterion:TALK-13].
- Given Return while the Ask bar has the keyboard, then one press approves one card, 0.7 seconds after it came. A held key, a second fast press, a text field and a program approve nothing [criterion:TALK-14].
- Given a finished step that Vetro can take back, then its row has the button **Undo**. A later step with nothing to take back has no button for the earlier one. Its key stays at the sign Z on each layout [criterion:TALK-15].
- Given Ask turned off, then the card shows the nine facts before **Turn On and Talk**. Given the setup, then the key ⌃⇧Space stays off until one click [criterion:TALK-16].
- Given a card that waits, then the microphone button is there and never changes the card. While a microphone is open, the menu bar panel says it and can stop it. Red shows only while a microphone is open [criterion:TALK-17].
- Given a state of voice, then one card shows its step one time. The microphone page has two choices, and Advanced has the others [criterion:TALK-18].
- Given a speech language, then each example of Vetro finds its step in that language [criterion:TALK-19].
- Given each choice of **Ask for Approval**, then the pages of Ask show the one promise of that choice. No fixed text promises more [criterion:TALK-20].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| TALK-1 | `desktop-talk-correct`, `desktop-talk-later-steps`, `desktop-talk-append`, `desktop-talk-loop`, `desktop-talk-early` | `apps/HostMacTests/DesktopTalkTests.swift` |
| TALK-1 | `desktop-commander-review` | `apps/HostMacTests/DesktopSkillTests.swift` |
| TALK-2 | `desktop-talk-consent`, `desktop-talk-hand` | `apps/HostMacTests/DesktopTalkTests.swift` |
| TALK-2 | `desktop-skill-typed-hand` | `apps/HostMacTests/DesktopSkillRecorderHandTests.swift` |
| TALK-2 | `desktop-intent-draft` | `apps/HostMacTests/DesktopTalkGalleryTests.swift` |
| TALK-3 | `desktop-talk-halt`, `desktop-talk-start`, `desktop-talk-result`, `desktop-talk-already` | `apps/HostMacTests/DesktopTalkTests.swift` |
| TALK-4 | `desktop-talk-typing`, `desktop-talk-exact` | `apps/HostMacTests/DesktopTalkTests.swift` |
| TALK-5 | `desktop-skill-digest`, `desktop-skill-steps`, `desktop-skill-scope`, `desktop-skill-plan-scope`, `desktop-skill-app`, `desktop-skill-consent` | `apps/HostMacTests/DesktopSkillTests.swift` |
| TALK-5 | `desktop-skill-exact`, `desktop-skill-limits`, `desktop-skill-route`, `desktop-skill-gate`, `desktop-skill-edit`, `desktop-skill-files`, `desktop-skill-near`, `desktop-skill-field` | `apps/HostMacTests/DesktopSkillTests.swift` |
| TALK-5 | `desktop-skill-again`, `desktop-skill-warning` | `apps/HostMacTests/DesktopSkillStoreTests.swift` |
| TALK-5 | `desktop-skill-injection` | `Tests/CommanderTests/SkillTests.swift` |
| TALK-5 | `desktop-skill-plan-app` | `Tests/CommanderTests/CommanderTests.swift` |
| TALK-1 | `desktop-talk-split` | `Tests/CommanderTests/CommanderTests.swift` |
| TALK-1 | `desktop-talk-bound` | `Tests/CommanderTests/FollowUpTests.swift` |
| TALK-1 | `desktop-talk-front` | `Tests/CommanderTests/InterpreterTests.swift` |
| TALK-6 | `desktop-talk-forget`, `desktop-talk-quiet`, `desktop-talk-fold`, `desktop-talk-space` | `apps/HostMacTests/DesktopTalkEndTests.swift` |
| TALK-1 | `desktop-talk-names`, `desktop-talk-field`, `desktop-talk-pause` | `apps/HostMacTests/DesktopTalkTests.swift` |
| TALK-7 | `ask-unasked-known`, `ask-unasked-lasting`, `ask-unasked-place`, `ask-unasked-menu`, `ask-unasked-radio` | `Tests/AskEngineTests/UnaskedStepTests.swift` |
| TALK-7 | `desktop-approval-default`, `desktop-approval-free`, `desktop-approval-asks`, `desktop-approval-page`, `desktop-approval-menu`, `desktop-approval-windows`, `desktop-approval-calculator`, `desktop-approval-site`, `desktop-approval-radio`, `desktop-approval-queue`, `desktop-approval-hold`, `desktop-approval-calendar`, `desktop-approval-stop`, `desktop-approval-limits`, `desktop-approval-plan` | `apps/HostMacTests/DesktopApprovalTests.swift` |
| TALK-7 | `desktop-approval-skill` | `Tests/CommanderTests/SkillTests.swift` |
| TALK-7 | `desktop-approval-hand`, `desktop-approval-choice`, `desktop-approval-draft`, `desktop-approval-consent`, `desktop-approval-guess` | `apps/HostMacTests/DesktopTrustTests.swift` |
| TALK-7 | `hand-old-click` | `apps/HostMacTests/HostAnswerByHandTests.swift` |
| TALK-8 | `desktop-approval-tool`, `desktop-approval-phone` | `apps/HostMacTests/DesktopTrustTests.swift` |
| TALK-9 | `desktop-mic-lock`, `desktop-mic-calibration` | `apps/HostMacTests/DesktopOpenMicrophoneTests.swift` |
| TALK-10 | `desktop-target-reason`, `desktop-target-follows`, `desktop-target-off`, `desktop-target-return`, `desktop-hold-release`, `desktop-target-ends`, `desktop-target-skip`, `desktop-target-window`, `desktop-mic-wish` | `apps/HostMacTests/DesktopTargetTests.swift` |
| TALK-10 | `ask-key-layout-hold` | `apps/HostMacTests/DesktopShortcutLayoutTests.swift` |
| TALK-11 | `desktop-voice-fault`, `desktop-voice-first`, `desktop-voice-file`, `desktop-voice-cancel`, `desktop-voice-settings`, `desktop-voice-question`, `desktop-voice-language`, `desktop-voice-key`, `desktop-voice-prompt`, `desktop-voice-later`, `desktop-voice-other`, `desktop-voice-answered` | `apps/HostMacTests/DesktopVoiceFaultTests.swift` |
| TALK-12 | `desktop-end-quiet`, `desktop-end-silent`, `desktop-end-iphone`, `desktop-end-closed`, `desktop-end-app`, `desktop-end-dictation`, `desktop-end-time`, `desktop-end-old`, `desktop-end-late`, `desktop-end-page`, `desktop-end-stalled` | `apps/HostMacTests/DesktopVoiceEndTests.swift` |
| TALK-1 | `desktop-talk-between` | `apps/HostMacTests/DesktopVoiceEndTests.swift` |
| TALK-17 | `desktop-mic-closed` | `apps/HostMacTests/DesktopVoiceEndTests.swift` |
| TALK-12 | `desktop-end-phone` | `apps/HostMacTests/DesktopMicrophoneListTests.swift` |
| TALK-13 | `desktop-mic-list`, `desktop-mic-lost`, `desktop-mic-follows`, `desktop-mic-steps`, `desktop-mic-name`, `desktop-mic-named`, `desktop-mic-stays` | `apps/HostMacTests/DesktopMicrophoneListTests.swift` |
| TALK-14 | `desktop-return-twice`, `desktop-return-held`, `desktop-return-place`, `desktop-return-rest`, `desktop-return-card` | `apps/HostMacTests/DesktopReturnTests.swift` |
| TALK-15 | `desktop-undo-button`, `desktop-undo-row`, `desktop-undo-step`, `desktop-undo-earlier`, `desktop-undo-hand`, `desktop-undo-tool`, `desktop-undo-show`, `desktop-undo-point`, `desktop-undo-mode`, `desktop-undo-refused`, `desktop-undo-waits`, `desktop-undo-count` | `apps/HostMacTests/DesktopUndoButtonTests.swift` |
| TALK-15 | `ask-key-layout`, `ask-key-sign` | `apps/HostMacTests/DesktopShortcutLayoutTests.swift` |
| TALK-15 | `layout-follower` | `Tests/InputEngineTests/DrawnKeyInputTests.swift` |
| TALK-16 | `desktop-turn-on`, `desktop-setup-guide` | `apps/HostMacTests/DesktopAskGalleryTests.swift` |
| TALK-17 | `desktop-mic-menu`, `desktop-mic-card`, `desktop-mic-finish`, `desktop-escape-hint`, `desktop-mic-again`, `desktop-mic-tool`, `desktop-mic-point`, `desktop-mic-voice`, `desktop-mic-red`, `desktop-mic-waits`, `desktop-mic-stale`, `desktop-escape-tool` | `apps/HostMacTests/DesktopOpenMicrophoneTests.swift` |
| TALK-18 | `desktop-voice-states`, `desktop-voice-choices` | `apps/HostMacTests/DesktopVoiceGalleryTests.swift` |
| TALK-19 | `voice-examples-english`, `voice-examples-limit`, `voice-examples-work`, `voice-examples-none` | `apps/HostMacTests/SpokenExamplesTests.swift` |
| TALK-20 | `ask-one-promise`, `ask-promise-shown` | `apps/HostMacTests/AskPaneTests.swift` |
| TALK-14 | `desktop-files-rest` | `apps/HostMacTests/DesktopFilingTests.swift` |

## Measurements

These runs used an M5 Max with 128 GB and macOS 27.3 on 29 December 2026. Other builds ran on the Mac at the same time. All requests, windows and voices were made for the test.

| Measurement | Result |
|---|---|
| End of speech to the review card. Ten requests, two generated voices, Whisper Base, a sample window | Median 0.45 s, slowest 0.51 s in three runs |
| 12 rare names, two generated voices, Whisper Base, with and without the names of the window | 13 of 24 right with the names, 10 without. One name got worse |
| Read a sample window with 50 controls through Accessibility, 15 times | Median 19 ms, slowest 84 ms |
| Approval to a finished step in that window, 13 times | Median 120 ms, slowest 235 ms |
| 11 whole tasks in that window, with follow-ups and up to three steps | 9 reached, 2 stopped as they must, 0 wrong |
| Rules with no model on 517 sample requests | 0 wrong controls |
| 117 requests with the words of speech recognition, rules and the built-in model | 97 right, 16 questions, 1 with no answer, 3 wrong suggestions |
| 16 goals with one or more apps, rules and the built-in model | 13 right, 2 with no plan, 1 in a different order |
| 10 of these goals, the downloaded model with no rules | 6 right, 4 with no plan, 0 wrong. Median 0.9 s, and 14.4 s for the first one, which loads the model |

- The 16 goals also helped to write the rules. They give no independent rate.
- The three wrong suggestions came from misheard words. A person must select a suggestion first and then approve the step.
- The first row starts at the last loud sample of the recording. A real microphone, a room and a real app add time.
- The language files of Apple Speech were not on this Mac, so no row uses that engine.

These commands repeat the checks. The first one shows a small sample window for some seconds.

```sh
./scripts/run-ask-tasks.sh
VETRO_LIVE_ASK=ask-samples-spoken swift test --filter AskModelReport
VETRO_LIVE_COMMANDER=1 swift test --filter CommanderReport
```
