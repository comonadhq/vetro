# Voice on the Phone Contract

This document gives the rules for the microphone on the iPhone and iPad. Two functions use it: dictation into the Mac and the Ask page. The page for the ChatGPT app uses it too.
`b20-s4-dictation-languages-contract.md` holds the languages. `ask-contract.md` holds what Ask does with a request.

## Question of iOS

- `askForMicrophone` is the one place that asks iOS for the microphone. Each start uses it.
- While the question is open, it is a question of Vetro (`privacy-level-contract.md`). The page stays sharp, and the start stays valid.
- After Allow, Vetro waits for 2 seconds at most until the app is active and has its focus again. Then it listens with no second tap.
- The microphone never opens while the app is inactive.
- The background, App Lock and the end of the Session stop the start.
- After a refusal, one sentence and Open Settings show. Typing always works.

## Words of the ChatGPT page

- Another text field on the Mac, another Session and App Lock clear the words. An inactive moment keeps them.

## Acceptance criteria

- Given a first tap on a microphone and Allow, then Vetro listens one time and only in an active app. Given the background or a refusal, then it opens no microphone [criterion:VOICE-ASK-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| VOICE-ASK-1 | `voice-question-key`, `voice-question-background`, `voice-question-refused` | `apps/ClientAppleTests/DictationSwitchTests+Microphone.swift` |
| VOICE-ASK-1 | `voice-question-ask` | `apps/ClientAppleTests/AskVoiceTests.swift` |
| VOICE-ASK-1 | `voice-question-companion`, `voice-words-companion` | `apps/ClientAppleTests/CompanionTests.swift` |

## Limits

- Nobody can speak into the simulator. The words, the headphones, a call and the first question of iOS need a real iPhone.
