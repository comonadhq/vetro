# B20/S4 Dictation Languages Contract

This document gives the rules for dictation in one or two languages (`#161`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decision.

## Choice

- A person chooses one or two languages (`DictationLanguages`). The first one is active. The device keeps them.
- With no choice, the language of the phone is active.
- The list is a sheet in Settings, Keyboard & Trackpad. It shows the chosen, the installed and the phone languages first, and then all others.
- A tap on an installed language chooses it. A tap on a chosen one removes it. The last one stays.

## Language key

- The key shows only with two languages. It sits between the microphone and Space, or beside Space when the microphone is in the other half.
- It takes one column from Space. No other key moves.
- Its text is the short name of the active language. For two regions of one language, it is the region.
- VoiceOver says the name of the key and the active language. The key is never selected. That state belongs to the microphone key.
- One tap changes the language. The key gives no sound and no light tap, because the microphone can be open.

## Change during dictation

- The key shows the new language at once.
- The microphone stops, and the final text of the first language goes to the Mac one time. Then the microphone starts in the other language.
- Text that is not final never goes to the Mac.
- A second tap during the change only changes the language. There is one new start.
- Stop, View Only, App Lock, the background, a sheet and a lost connection during the change give no new start.
- Stop during the change still sends the final text.
- After Stop, a tap on the key only changes the language, also before the final text is there.
- The first text after the change gets one space when neither side has one. Japanese, Chinese, Cantonese and Thai get none.
- A new start by the person uses no word of an older dictation.

## Speech files

- The phone reserves and loads nothing before the person agrees (`SpeechAnalyzerDictationBackend+Assets.swift`).
- A language with no files asks one question. In the sheet, the sheet asks. From the microphone key, the Session asks. On the Ask page and the page for the ChatGPT app, a card asks (`voice-phone-contract.md`).
- The reason why dictation stopped shows before a download. Dismiss clears only the notice that shows.
- App Lock closes the question. A running download continues.
- One download runs at a time, and it holds the second place. A tap on the microphone during a download asks nothing. The row and the banner show the percent. Stop ends it at once, and late progress does nothing.
- At the end of a download, VoiceOver says the text of the banner (`spokenDownloadEnd`). While the list of languages is open, the text asks for no tap, because the focus is on a row there. It says nothing while App Lock covers the app, and nothing into a dictation. It says the text after that.
- After a failure or a stop, the phone frees the place of the language. The text gives the next step.
- In the sheet, a tap on a failed language or on the only language with no files asks again.
- At the limit of iOS, a download frees only the places of languages that are not chosen.
- A language that is ready never opens the microphone by itself. With dictation off, it becomes the active one. During dictation it goes second, and a chosen language keeps its place.
- The speech stays on the device. The Host and the wire do not change.

## Limits

- The number of languages that iOS keeps, the end of a transfer after Stop and the gap at a change need a real device.
- The phone keyboard has its own microphone from iOS. The language key shows only on the Mac keys.

## Acceptance criteria

- Given two languages, then one tap on the key changes the language of dictation [criterion:DICT-LANG-1].
- Given a change during dictation, then the final text goes one time and the other language starts one time [criterion:DICT-SWITCH-1].
- Given a stop during a change, then no new start follows [criterion:DICT-SWITCH-2].
- Given a language with no files, then the phone asks first and shows the percent of the download [criterion:DICT-FILES-1].
- Given a stop or a failure of a download, then the language stays out and the text gives the next step [criterion:DICT-FILES-2].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| DICT-LANG-1 | `dictation-language-pair`, `dictation-language-stored`, `dictation-chip-text`, `dictation-language-same`, `dictation-chip-layout`, `dictation-chip-spoken` | `apps/ClientAppleTests/DictationLanguagesTests.swift` |
| DICT-LANG-1 | `dictation-chip-view-only` | `apps/ClientAppleTests/DictationSwitchTests.swift` |
| DICT-LANG-1 | `dictation-download-keeps-active` | `apps/ClientAppleTests/DictationSwitchTests+Downloads.swift` |
| DICT-SWITCH-1 | `dictation-switch-space` | `apps/ClientAppleTests/DictationLanguagesTests.swift` |
| DICT-SWITCH-1 | `dictation-switch-commits-once`, `dictation-switch-twice`, `dictation-switch-preparing` | `apps/ClientAppleTests/DictationSwitchTests.swift` |
| DICT-SWITCH-1 | `dictation-switch-space-fresh`, `dictation-switch-space-language` | `apps/ClientAppleTests/DictationSwitchTests+Changes.swift` |
| DICT-SWITCH-2 | `dictation-switch-stop` | `apps/ClientAppleTests/DictationSwitchTests.swift` |
| DICT-SWITCH-2 | `dictation-switch-after-stop`, `dictation-switch-stop-text` | `apps/ClientAppleTests/DictationSwitchTests+Changes.swift` |
| DICT-FILES-1 | `dictation-download-asks`, `dictation-download-ready` | `apps/ClientAppleTests/DictationSwitchTests.swift` |
| DICT-FILES-1 | `dictation-download-one`, `dictation-question-lock` | `apps/ClientAppleTests/DictationSwitchTests+Downloads.swift` |
| DICT-FILES-2 | `dictation-download-stop`, `dictation-download-fails` | `apps/ClientAppleTests/DictationSwitchTests.swift` |
| DICT-FILES-2 | `dictation-download-chosen`, `dictation-download-after-stop`, `dictation-download-place`, `dictation-banner-failure`, `dictation-banner-full-text`, `dictation-download-spoken`, `dictation-download-spoken-later` | `apps/ClientAppleTests/DictationSwitchTests+Downloads.swift` |
| DICT-FILES-2 | `dictation-download-keeps-chosen` | `apps/ClientAppleTests/DictationLanguagesTests.swift` |
