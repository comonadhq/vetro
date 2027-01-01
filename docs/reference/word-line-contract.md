# Word Line Contract

This document gives the rules for an iPhone or iPad that is the microphone of Ask on the Mac. ADR 0037 has the decision, and `formal/WordLine.tla` has the model.

## State of the work

- The code and its tests are complete. No person spoke through it on real devices.
- The build condition is `VETRO_WORD_LINE`. It is on in Debug and off in Release. The owner turns it on after the hand test.
- `Config/Base.xcconfig` has the list of the files of the part. A release leaves these files out, also their texts.
- When the part ships, the text of the iOS question must name Use as Microphone. A test compares the two.

## Line

- Mode `0x06` runs the checks of the short requests of ADR 0012. A copied first message fails at the confirmation, takes no place and ends no open line.
- The line opens no Session. `activeSessionID` stays empty, and Ask stays open.
- The connection gives its place for new connections back before the first word.
- One line is open at a time. The same phone replaces its own line. A second phone hears that the Mac is busy.
- A side repeats its newest message after 2 quiet seconds. A side that hears nothing for 6 seconds ends the line.
- The side that says goodbye keeps the line open until the other side closes it, for 1 second at most. So the last words arrive also over Tailscale.
- A closer of the Host also removes the words that Ask did not read yet. Ask looks at the line again before it uses each word. So a word that it took just before the closer does nothing. After a stop or a lost network, Ask reads the words that came before it. A phone that leaves takes its waiting words with it.
- With no handler, and through a tunnel, the Host answers as an older Mac.
- After this answer, the phone sends the probe of a connection check on a new path. A path in Tailscale takes only one connection. So the phone also finds an older Mac in Tailscale and asks for an update of Vetro for Mac.
- A dial has 6 seconds at most for each address, and the probe uses the time that is left. A Tailscale path that comes later holds no dial, and Vetro closes it.

## Messages

| From | Message | Meaning |
|---|---|---|
| Phone | `prepares` | The microphone is not open yet |
| Phone | `listens` | The microphone is open |
| Phone | `hears` | The full sentence up to now, with its number |
| Phone | `closed` | The reason of the end |
| Mac | `state` | The language, the number of the sentence, the number of the last drop and what the Mac does |
| Mac | `ended` | The reason of the end |

- A message has 4 KiB at most, and a sentence has 2 KiB at most. The words have no control characters.
- A repeat does nothing. A message with an old number does nothing. After an end, nothing acts.
- The Mac decides where a sentence ends. It then asks for the next number. The phone sends the final words of the old sentence.
- In a queue, the newest text takes the place of the older text. The final words of the last cut stay beside the final words of the sentence after it.
- A stop waits behind the newest words in a queue, also when these words have no final text yet.
- When the final words do not come in 1 second, the Mac takes the words that it knew at the cut.
- A drop is no cut. The Mac drops a sentence after a change of the app in front, after “stop”, and when a person types in the empty bar. No word of a dropped sentence goes into a later one.
- Each state repeats the number of the last drop (`dropsBefore`). So a state that takes the place of an older one in a queue loses no drop, and a repeat drops nothing more.

## Phone

- **Use as Microphone** is in the card of a paired Mac and in the search. On an iPad, it is on the page of the Mac.
- It is not there during a Session or in the sample Mac.
- The order is: the Vetro Plan, the connection, the answer of the Mac, the question of iOS, the speech file, the microphone. A refusal of the Mac asks iOS nothing.
- The microphone is open only while the page is open and Vetro is active. The round button is red only then, and one tap stops it.
- Stop sends the last words. Vetro never starts again by itself.
- When the Vetro Plan ends, the microphone closes and the phone sends no more words. The phone shows the payment page, and the Mac says that the phone left.
- When the plan ends just after Stop, the phone also holds back its last words.
- A tap waits for the Tailscale node for 3 seconds at most, as each other connection does. In the background, a tap starts no node and opens no path.
- Each installed variant of the language is good. An English (UK) Mac thus needs no download on an English (US) phone.
- Apple Speech cuts at the last sound that it got, and not at a named time. So the phone closes words only in a pause of 0.3 seconds.
- In a loud room, words that stay the same for 0.7 seconds are also a pause.
- A cut outside of a pause closes nothing. The words then go on into the next sentence, so a cut that comes too early loses no word.
- When the final text has more words than the cut, the phone divides it after the words of the old sentence. Capital letters, accents and full stops make no difference. When the phone does not find the old words, the full text goes only into the next sentence. So no instruction goes to the Mac two times.
- After a drop, the phone waits for the next final text and removes the words from before the drop. In the middle of speech it does not know where these words end. It then sends no word until the next pause.
- After 45 seconds with no word, the microphone closes. A repeat of the Mac does not start the time again. While the Mac works on a request, the time does not run.
- With Ask off, the phone waits for 1 minute at most.

## Mac

- `WordLineAdmission` decides who may talk. A control Session, a lock, a password field, View-Only, a connected tool that waits and open work of the person refuse the phone.
- With Ask off, the bar names the phone and asks one time. **Turn On and Talk** needs a hand. It uses the phone and does not open the microphone of the Mac.
- The bar opens with no keyboard focus. So the next key still goes to the app in front.
- The bar says “Listening through” with the name of the phone from the list of paired devices. The microphone button is red while the phone has an open microphone, also while the person types or no window is in front.
- Each step waits for a hand on the Mac, also with **Destructive steps only**. The lock holds for the full request, also after the phone went away. Words that the phone said stay its words when it leaves before Vetro reads them. They also stay locked when the person puts them back into the field with Change, Edit Request or Edit Steps. The lock holds while one word of the phone is in the field, also after cut and paste (`PhoneDraft`). Words that the person typed beside them stay free, also after a second Change. A spoken correction on the Mac keeps the lock on the later steps. Words of a phone that are no request change nothing.
- Words of a phone never start, save or discard a recording of a skill. After Change, the card names ⌃⌥W, and that key needs a hand on the Mac.
- Vetro knows the words of a phone before they come into the field. So Return waits for a hand also while Vetro still reads them. Vetro knows each word for 5 minutes after its last use (`PhoneMemory`). A request that mixes them with other words is also a use. It keeps a mark of the word and not the word, so the mark stays when Vetro forgets a conversation. Vetro compares each typed or pasted request with these marks, also in **New Request…** and after **Clear**. A request that shares no word with them is a request of the hand. The same words into the microphone of the Mac are a new request of the person at the Mac.
- The phone can end a talk, but it ends no open step of the person. When the person made the open request, a stop of the phone ends only the talk of the phone. It also ends no dictation and no sentence that the person says to the Mac. The Undo of the last step stays. Each new request says who made it, also when a shared word keeps the lock. A phone request that the person changes and sends again is a request of the person.
- After a stop on the phone or a lost line, Ask reads each sentence that the Mac got. It finishes the sentence of the cut and then reads the next one. When the next one is a request that Ask knows, it follows the open step, also with no verb (“Next Page”). Each of their steps waits for a hand. A block and a removal of the phone drop all these words.
- The bar that a phone opened with Ask off closes when the phone goes away.
- Switch to English ends the talk of a phone. It does not open the microphone of the Mac.
- Each block and a control Session end the line, also while the phone waits. The Host looks 10 times a second and again before each word. The sleep of the Mac ends the talk in the same turn.
- With no window in front, the phone says that the Mac needs a hand.

## Model

`formal/WordLine.tla` has the page, the microphone, the line, the words that Ask uses, the open request, the hand and each block. TLC finds 22,900 states and no error.

- A word or a step that Ask uses with no look at the block breaks `NoWordActsInABlockOrASession`.
- A spoken yes that approves, a word that sets no lock, and a changed request with no lock break `WordsApproveNothing`. The spoken yes breaks it also for a request that the person typed.
- A page that closes before its microphone breaks `NoMicrophoneWithNoPage`.

## Acceptance criteria

- Given a phone that lends its microphone, then no Session starts and no other device loses its Session [criterion:WORD-LINE-1].
- Given a message, then only a word or a state passes, and a repeat or an old number does nothing [criterion:WORD-RULES-1].
- Given a closer of the Host, a block or a lost network, then the line and the microphone end [criterion:WORD-END-1].
- Given a cut at any time, then each word is in its own sentence and none is lost [criterion:WORD-EAR-1].
- Given a phone, then the microphone opens only after a tap, the answer of the Mac and the permission [criterion:WORD-START-1].
- Given words of a phone, then no step runs with no hand on the Mac, and the bar takes no key [criterion:WORD-HAND-1].
- Given a person at the Mac, then a phone can talk with one click at most and ends no open work [criterion:WORD-MAC-1].
- Given a release, then it has no file, text or name of a part that is not ready [criterion:WORD-PART-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| WORD-LINE-1 | `word-no-session`, `word-beside-session`, `word-own-session`, `word-one-line`, `word-copied-message`, `word-kind`, `word-old-mac`, `word-old-mac-tailscale`, `word-only-paired`, `word-local-way` | `Tests/NetworkAdaptersTests/WordLineNetworkTests.swift` |
| WORD-LINE-1 | `word-late-path`, `word-late-path-check` | `Tests/NetworkAdaptersTests/WordLineDialTests.swift` |
| WORD-RULES-1 | `word-codec`, `word-closed`, `word-limits`, `word-laws`, `word-two-finals`, `word-stop-partial`, `word-left-words`, `word-mac`, `word-give-up`, `word-rest`, `word-mac-end`, `word-mac-open`, `word-phone`, `word-phone-end`, `word-drop` | `Tests/CoreProtocolTests/WordLineTests.swift` |
| WORD-RULES-1 | `word-foreign-frame` | `Tests/NetworkAdaptersTests/WordLineNetworkTests.swift` |
| WORD-END-1 | `word-closers`, `word-frame-check`, `word-revoke-send`, `word-revoke-taken`, `word-goodbye-race` | `Tests/NetworkAdaptersTests/WordLineCloserTests.swift` |
| WORD-END-1 | `word-silence`, `word-last-words`, `word-last-way` | `Tests/NetworkAdaptersTests/WordLineNetworkTests.swift` |
| WORD-END-1 | `word-closed-queue`, `word-left-late` | `Tests/NetworkAdaptersTests/WordLineQueueTests.swift` |
| WORD-END-1 | `word-tailscale` | `Tests/NetworkAdaptersTests/TailnetPeerRecheckTests.swift` |
| WORD-END-1 | `lend-ends`, `lend-stop`, `lend-quiet`, `lend-waits` | `apps/ClientAppleTests/LentMicrophoneTests.swift` |
| WORD-END-1 | `lend-tailscale-away`, `lend-plan-end`, `lend-plan-stop`, `lend-plan-lost` | `apps/ClientAppleTests/LentMicrophoneLimitTests.swift` |
| WORD-END-1 | `phone-ends`, `phone-gone`, `phone-removed`, `phone-no-window`, `phone-sleep` | `apps/HostMacTests/PhoneEarTests.swift` |
| WORD-END-1 | `phone-lost` | `apps/HostMacTests/PhoneEarStateTests.swift` |
| WORD-EAR-1 | `ear-cut`, `ear-late-cut`, `ear-early-cut`, `ear-late-final`, `ear-same-words`, `ear-loud-room`, `ear-old-number`, `ear-finish`, `ear-pause`, `ear-language`, `ear-drop`, `ear-drop-cut` | `apps/ClientAppleTests/EarSentencesTests.swift` |
| WORD-EAR-1 | `phone-early-words`, `phone-next-sentence`, `phone-next-step`, `phone-next-yes` | `apps/HostMacTests/PhoneEarTests.swift` |
| WORD-EAR-1 | `phone-app-switch`, `phone-app-switch-typing` | `apps/HostMacTests/PhoneEarStateTests.swift` |
| WORD-EAR-1 | `lend-drop` | `apps/ClientAppleTests/LentMicrophoneLimitTests.swift` |
| WORD-START-1 | `lend-after-lock`, `lend-order`, `lend-refused`, `lend-plan`, `lend-words`, `lend-speech`, `lend-texts`, `lend-row`, `lend-tailscale` | `apps/ClientAppleTests/LentMicrophoneTests.swift` |
| WORD-HAND-1 | `phone-hand`, `phone-hand-rest`, `phone-hand-new`, `phone-hand-mix`, `phone-hand-edit`, `phone-hand-promise`, `phone-hand-front`, `phone-hand-correct`, `phone-hand-cut`, `phone-hand-twice`, `phone-hand-over`, `phone-hand-dropped`, `phone-hand-noise`, `phone-hand-paste`, `phone-hand-early`, `phone-hand-memory`, `phone-hand-reused`, `phone-no-keys`, `phone-hand-added`, `phone-hand-shared`, `phone-hand-recorder`, `phone-hand-again` | `apps/HostMacTests/PhoneHandTests.swift` |
| WORD-HAND-1 | `phone-hand-late` | `apps/HostMacTests/PhoneEarTests.swift` |
| WORD-MAC-1 | `phone-keeps-ask`, `phone-consent`, `phone-open-work`, `phone-keeps-undo`, `phone-bar`, `phone-english`, `phone-language`, `phone-admission` | `apps/HostMacTests/PhoneEarTests.swift` |
| WORD-MAC-1 | `phone-hand-stop`, `phone-hand-owner` | `apps/HostMacTests/PhoneHandTests.swift` |
| WORD-MAC-1 | `phone-mic-red` | `apps/HostMacTests/PhoneEarStateTests.swift` |
| WORD-PART-1 | `parts-in-debug`, `parts-left-out`, `lend-languages` | `apps/ClientAppleTests/BuildPartTests.swift` |
| WORD-PART-1 | `client-release-archive` | `scripts/verify-client-release-archive.sh` |

## Only real devices can show this

- The recognizer runs for 10 minutes on an iPhone, with its heat and its battery use.
- The time from the last word to the card on the Mac, and the words in a normal room.
- The first question of iOS, a phone call, headphones and VoiceOver with the open microphone.
- The use over Tailscale on mobile data.
- A change of the app in front in the middle of a sentence. Speech can give a word late, and the phone does not know that the word came before the change.
- Two sentences with a pause between them. Apple does not promise a final result for text that did not change, but each run on a Mac had one.
