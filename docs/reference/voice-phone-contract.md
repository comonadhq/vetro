# Voice on the Phone Contract

This document gives the rules for the microphone on the iPhone and iPad. Two functions use it: dictation into the Mac and the Ask page. The page for the ChatGPT app uses it too.
A third function lends the microphone to Ask on the Mac (`word-line-contract.md`).
`b20-s4-dictation-languages-contract.md` holds the languages. `ask-contract.md` holds what Ask does with a request.

## Question of iOS

- `askForMicrophone` is the one place that asks iOS for the microphone. Each start uses it.
- While the question is open, it is a question of Vetro (`privacy-level-contract.md`). The page stays sharp, and the start stays valid.
- After Allow, Vetro waits for 2 seconds at most until the app is active and has its focus again. Then it listens with no second tap.
- The question of Vetro ends with the answer and not with this wait. An app that stays inactive after the answer thus gets its cover, and the clock of App Lock starts.
- The microphone never opens while the app is inactive.
- The background, App Lock and the end of the Session stop the start.
- After a refusal, one sentence and Open Settings show. Typing always works.
- While no keyboard shows, the row Dictation in Controls starts the same dictation. No keyboard opens for it. The row has no red, because the message of the open microphone shows it.

## Page for the ChatGPT app

- The title is Dictate to a Mac App, and no title or button has a brand. The last line is: "Vetro is not made by OpenAI."
- Another text field on the Mac, another Session and App Lock clear the words. An inactive moment keeps them, also the tentative words, and the page says why the microphone closed.
- In a password field or during Secure Input, the page has no field, no microphone and no way to send. It says why.

## Voice and an approval card

- When a card opens, the microphone closes. The page says: "Answer the card by hand first. Your voice can’t approve."
- The sentence goes away with the card. A person who only typed never sees it.
- When a yes reaches Vetro after a card opened, the phone says: "Almost. Vetro needs your hand for this." The request stays in the field.

## Stop words

- While Ask works, a phrase that starts with a stop word stops the work one time. "Pause the music" also stops it.
- With no open work, only a phrase of stop words stops something. It closes the microphone after one second with no more words, and it gives no request.
- With no open work, each longer phrase is a request, for example "Pause the music".
- Vetro tests the full text and not one part of it.

## A Mac that takes no input

- The microphone closes when the Mac locks, when View-Only goes on, and at each other `InputBlockReason`. The message of the block says why and gives the next step.
- A tap on the microphone during a block opens no microphone. It shows the same message.
- In a password field, the microphone closes. The message is: "Vetro does not listen in a password field. Type it instead." It goes away with the field.
- The Mac gives no password focus for a field that the picture does not show, for example a field on another display. It still reports that Secure Input is on. This report closes the microphone in the same way, and the message goes away with Secure Input.
- `sendDictatedInput` checks the block, the password field and Secure Input again.
- The phone can learn about a password field later than the last words arrive. For this reason, `handleSurfaceInput` on the Mac refuses `dictatedText` during Secure Input. Typed text and keys still pass, because a person sends them by hand. So no spoken word goes into a password field.
- The message of an open microphone has its own kind, `openMicrophone`. It stays in reach below each other message, with Stop.
- Red shows an open microphone and no other thing about the microphone. The key and the symbol are blue while the microphone starts or finishes.

## A microphone that changes

- `MicrophoneWatch` hears when headphones connect or leave and iOS stops the audio engine of Vetro. The change of another engine does nothing.
- Vetro closes the microphone, waits for the last words and keeps them. Then it says: "The microphone changed. Tap to go on."
- After a call or another app that takes the microphone, it says: "A call or another app took the microphone. Tap to go on."
- Vetro never opens the microphone again by itself.

## Time limits

- After 45 seconds with no word, the microphone closes. The message is: "Stopped after 45 quiet seconds." Each word starts the time again. `VoiceTiming` holds the time for both apps.
- After Stop, the phone waits for the last words for 3 seconds at most. Then it says: "Vetro missed the last words. Check your text."

## A speech file that is missing

- A page shows one card for the file (`VoiceFile`). It has the name of the language, one sentence and one button.
- The steps of the card are Download, the percent with Stop, and "English (UK) is ready. Tap to speak." After a real failure, it has Try Again.
- The download of another language does not hide a reason, and it does not change the hint of the field.
- Only a real failure says that a download failed.
- The page opens no question above itself. The question of the Session stays for the microphone key (`b20-s4-dictation-languages-contract.md`).
- At the end of a download, the microphone stays closed until a tap.

## One microphone in the Ask field

- The keyboard opens with a tap in the field, or by itself with a hardware keyboard. So the page shows one microphone and not two.
- The field has one round microphone at its end. It is grey while it is closed and red while it is open.
- A tap starts it, and a tap ends it. The words stay in the field, so the person can edit them. Nothing goes to the Mac.
- A hold of 0.35 seconds starts it, and the lift ends it and sends the text of the field (`MicrophoneHold`). A lift before the microphone is open sends nothing. A touch that iOS cancels sends nothing and keeps the words.
- When iOS asks during a hold, the finger must lift. After Allow, Vetro listens as after a tap.
- The words show in the field while the person speaks. Final words have the first text color, and tentative words have the second one.
- VoiceOver calls the button "Speak" and then "Done". It needs no hold.
- A sent request passes the checks for the Session, the front app, an open card and the stop words. A request that does not pass stays in the field.

## A reason for each end

- Each end that the person did not ask for gives one sentence (`DictationCancellationReason`). Examples are "You left Vetro, so it stopped listening." and "A page covered the Mac, so Vetro stopped listening."
- An end with no word at all says: "Vetro heard nothing. Tap to try again."
- Vetro shows one reason one time. A request that does not pass shows its reason below its text, and not a second time.
- When a call also makes Vetro inactive, the reason names the call.
- When the display of the Mac changes, Ask says: "The Mac display changed. Tap to go on."
- A reason that needs no answer has the life of news (`phone-messages-contract.md`). A failure stays until Dismiss.
- A sentence that asks for a tap has the button Speak, because the microphone key can be out of view.
- The text of a request stays on the phone when the display, the front app or a block changes, and at an inactive moment. The tentative words stay too, because the person checks the request before it goes out.
- After a change of the front app, the page says which app is in front now.
- Only the end of the Session, App Lock and the closed page delete the text.
- Dictation into the Mac loses its tentative words at an interruption, because such text never goes out by itself.

## Text of the iOS question

- The question of iOS names both uses, typing on the Mac and asking for a step, with one example. It has the same text in `project.yml`, `Info.plist` and `InfoPlist.xcstrings`, in 9 languages.
- The privacy policy of the website names both uses too.

## Acceptance criteria

- Given a first tap on a microphone and Allow, then Vetro listens one time and only in an active app. It needs no keyboard. Given the background or a refusal, then it opens no microphone [criterion:VOICE-ASK-1].
- Given a card, then no voice approves it. The sentence about the card goes away with the card [criterion:VOICE-CARD-1].
- Given a stop word and open work, then the work stops one time. Given no open work, then "Pause the music" is one request and "Stop" is none [criterion:VOICE-HALT-1].
- Given a block, a locked Mac or a password field, then the microphone closes and 0 later words go out. The phone says why [criterion:VOICE-BLOCK-1].
- Given a change of the microphone, then the words before it stay, the microphone closes one time, and a sentence says why [criterion:VOICE-CHANGE-1].
- Given 45 quiet seconds, then the microphone closes. Given a finish that hangs, then it ends after 3 seconds and the words before it stay [criterion:VOICE-TIME-1].
- Given a missing speech file on a page, then its name, one button and the progress show. No text says that a download failed before one started [criterion:VOICE-FILE-1].
- Given a tap, then the words stay in the field and 0 requests go out. Given a hold, then the lift sends the text of the field one time [criterion:VOICE-FIELD-1].
- Given an end that the person did not ask for, then one sentence gives the reason. A request keeps its text until the Session ends or App Lock closes [criterion:VOICE-END-1].
- Given the question of iOS for the microphone, then it names each use of the microphone in the build [criterion:VOICE-TEXT-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| VOICE-ASK-1 | `voice-question-ends` | `apps/ClientAppleTests/DictationSwitchTests+Ends.swift` |
| VOICE-ASK-1 | `voice-question-key`, `voice-question-background`, `voice-question-refused`, `voice-start-no-keyboard` | `apps/ClientAppleTests/DictationSwitchTests+Microphone.swift` |
| VOICE-ASK-1 | `dictation-in-controls` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| VOICE-ASK-1 | `voice-question-ask` | `apps/ClientAppleTests/AskVoiceTests.swift` |
| VOICE-ASK-1 | `voice-question-companion`, `voice-companion-field`, `voice-words-companion` | `apps/ClientAppleTests/CompanionTests.swift` |
| VOICE-CARD-1 | `voice-card-notice` | `apps/ClientAppleTests/AskVoiceTests.swift` |
| VOICE-CARD-1 | `voice-card-microphone` | `apps/ClientAppleTests/AskVoiceEndTests.swift` |
| VOICE-HALT-1 | `voice-halt-request`, `voice-halt-only`, `voice-halt-stops`, `voice-halt-microphone` | `apps/ClientAppleTests/AskVoiceTests.swift` |
| VOICE-HALT-1 | `voice-halt-open` | `apps/ClientAppleTests/AskVoiceEndTests.swift` |
| VOICE-BLOCK-1 | `voice-block-closes`, `voice-block-password`, `voice-block-secure`, `voice-block-lock`, `voice-in-reach` | `apps/ClientAppleTests/DictationSwitchTests+Microphone.swift` |
| VOICE-BLOCK-1 | `voice-password-once`, `voice-red` | `apps/ClientAppleTests/DictationSwitchTests+Ends.swift` |
| VOICE-BLOCK-1 | `voice-companion-password` | `apps/ClientAppleTests/CompanionTests.swift` |
| VOICE-BLOCK-1 | `input-dictation-secure` | `Tests/InputEngineTests/InputEngineLockSecurityTests.swift` |
| VOICE-CHANGE-1 | `voice-engine-watch` | `apps/ClientAppleTests/MicrophoneWatchTests.swift` |
| VOICE-CHANGE-1 | `voice-microphone-changed` | `apps/ClientAppleTests/DictationSwitchTests+Microphone.swift` |
| VOICE-CHANGE-1 | `voice-microphone-changed-ask` | `apps/ClientAppleTests/AskVoiceTests.swift` |
| VOICE-TIME-1 | `voice-quiet-end`, `voice-finish-limit` | `apps/ClientAppleTests/DictationSwitchTests+Microphone.swift` |
| VOICE-TIME-1 | `voice-limits-ask` | `apps/ClientAppleTests/AskVoiceTests.swift` |
| VOICE-TIME-1 | `voice-quiet-words` | `apps/ClientAppleTests/AskVoiceEndTests.swift` |
| VOICE-FILE-1 | `voice-file-name`, `voice-file-card`, `voice-file-download` | `apps/ClientAppleTests/AskVoiceTests.swift` |
| VOICE-FILE-1 | `voice-file-button` | `apps/ClientAppleUITests/AskVoiceUITests.swift` |
| VOICE-FILE-1 | `voice-ready-in-the-list`, `voice-message-buttons` | `apps/ClientAppleTests/DictationSwitchTests+Ends.swift` |
| VOICE-FIELD-1 | `voice-touch-steps` | `apps/ClientAppleTests/MicrophoneHoldTests.swift` |
| VOICE-FIELD-1 | `voice-real-touches` | `apps/ClientAppleUITests/AskVoiceUITests.swift` |
| VOICE-FIELD-1 | `voice-one-microphone`, `voice-tap-and-hold`, `voice-hold-early-lift`, `voice-words-colors` | `apps/ClientAppleTests/AskVoiceTests.swift` |
| VOICE-FIELD-1 | `voice-hint` | `apps/ClientAppleTests/AskVoiceEndTests.swift` |
| VOICE-END-1 | `voice-end-display`, `voice-end-front-app`, `voice-end-call`, `voice-one-reason` | `apps/ClientAppleTests/AskVoiceEndTests.swift` |
| VOICE-END-1 | `voice-switch-words` | `apps/ClientAppleTests/DictationSwitchTests+Ends.swift` |
| VOICE-END-1 | `voice-companion-left` | `apps/ClientAppleTests/CompanionTests.swift` |
| VOICE-END-1 | `voice-end-reason`, `voice-end-news` | `apps/ClientAppleTests/DictationSwitchTests+Microphone.swift` |
| VOICE-END-1 | `voice-words-stay`, `voice-words-lock`, `voice-heard-nothing` | `apps/ClientAppleTests/AskVoiceTests.swift` |
| VOICE-TEXT-1 | `voice-purpose-text` | `apps/ClientAppleTests/AskVoiceTests.swift` |

## Pictures

The Debug build has a screen for each step: `ask-compose`, `ask-compose-listening`, `ask-compose-missing-file`, `ask-compose-download`, `ask-compose-refused` and `dictation-listening`.

## Limits

- Nobody can speak into the simulator. The words, the headphones, a call and the first question of iOS need a real iPhone.
