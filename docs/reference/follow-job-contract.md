# Follow a Job Contract

This document gives the rules of Follow (`#245`). The phone follows one window of the Mac and presses a real button of its question.
`docs/adr/0020-one-approval-on-the-phone.md` holds the decision about Face ID. `docs/adr/0011-protocol-versions-for-v1-features.md` holds the message numbers.

## Mac reader

- `AccessibilityReader+Jobs.swift` reads one window. It looks each 2 seconds, and one look stops after 300 ms or 400 parts.
- The title, the progress bar and the question of the window go to the phone. No other text of the window goes there.
- A question is a sheet of the window or a modal window of the same app. A sheet with a progress bar is work and no question.
- A modal window goes before a sheet of the followed window, from front to back. The last sheet of the window in front is the question.
- When a question has the focus at the start, the Mac follows the window behind it.
- The job ends when its progress went away, or stayed at 100 percent, for 3 looks in a row. The Mac does not know if the work was good, so the phone says only "The Progress Ended".
- A window that showed no progress since its last question ends only when it closes.
- A slow app changes nothing on the phone. The Mac looks again. A slow first look gives a state with no progress.
- On another Space, the Mac cannot see a modal window of its own. Such a question and such a progress bar stay on the phone. This holds also for a sheet of that modal window. A bar or a sheet of the followed window can still end.
- When the text of one question changes two times with less than 3 equal looks between, its number and its text stay. The phone then offers only Open.
- After 3 equal looks, the question gets a new number, its text and its buttons.
- The Mac never presses a button by itself.

## Buttons

- The phone gets the real buttons, 6 at most, with their titles and their state.
- `WindowRules` offers buttons only for a question with texts, buttons, pictures and check boxes. Each title must be different.
- A check box shows in the message as `☑` or `☐` with its title. A box with no title or with a mixed state gives only Open.
- A text field, a password field or a menu in the question gives only Open. The same holds for a text that is too long.
- Questions of System Settings, Keychain Access, Passwords, the installer, the login window and Vetro give only Open.
- The same holds for each app in `/System/Library`, except Finder. The macOS prompts come from there.
- Open brings the window of the job to the front.

## Press

- An answer names the job, the question and the button. A new or changed question gets a new number.
- The Mac reads the full question again. Each part must be the same part with the same text and the same state.
- With each question, the Mac sends a number, and one more each second. An answer carries the last number that the phone had at the tap.
- The Mac refuses an answer when it sent that number more than 4 seconds ago on its own clock. A late network makes no old tap young.
- The Mac writes a log line, reads each part one more time inside the input gate, and presses one time.
- In that last look, the Mac also finds the question on top again. A new question in another window stops the press.
- The last look ends after 1.5 seconds, and it looks at the rights of the Session before each part.
- Directly before the press, the Mac looks again at View-Only, the sharing, the lock and the Accessibility permission.
- One answer runs at a time. It runs apart from the input of the phone, so a slow log holds no key and no Stop. `first-message-contract.md` has the limit for answers that wait.
- The last log line gets 2 seconds. The phone then gets its result with no wait for the line.
- `InputEngine.performWhenInputAllowed` is the gate of a key press. View-Only, a lock, Secure Input and an old picture stop the press.
- The log has the kind and the result. It has no title and no button.
- A press that is not ready in those 4 seconds does not come later. The phone waits 5 seconds, and it then says that it has no reply.
- An app that gives no answer to the press gives `unconfirmed`. The phone then says to look at the Mac.

## Names

- When the Mac is blocked, the phone gets the progress and the fact that a question exists. It gets no title and no text.
- The writer makes this choice at the moment of the send, as for the menu search. When it takes the names away, the next look sends them again.

## Phone

- Tell Me When It Is Done is in Windows. The search finds it too, also with its old name, Follow the Front Window.
- The start of Follow runs apart from the input of the phone, so a slow app holds no key and no Stop. Stop, a newer Follow and the end of the Session end a start that still reads. At most one start waits.
- A strip shows the app, the title and the progress. It has Stop. The end shows its full sentence, also at the largest text. The end rests for 0.7 seconds, so a tap for Stop does not close it.
- `phone-messages-contract.md` says when a question, the end and the progress show.
- One question gives one alert with a touch signal and a spoken text. The end and a lost connection give one more.
- An approval that arrives over an open question shows its strip. The answers of the question then rest again for 0.7 seconds.
- Review opens a panel in the place of the approval panel. The Mac picture stays visible.
- A tap in the first 0.7 seconds of a question does nothing. A question or a choice of buttons that changes under the finger waits again and says so.
- With no number of the Mac or with no picture, a tap sends nothing, and the panel says that the Mac is not ready.
- The phone sends one answer at a time. After 5 seconds with no result it says so, and it waits for the result or for the end of the Session.
- After a good press, the question goes away until the Mac sends it again. After a good press, the Mac sends its state again with the next look that reads the window. A look that started before the end of the press does not count.
- When the Mac gives no state in 5 seconds, the phone ends the job and tells the Mac to stop.
- After a lost Session, the phone says that Vetro stopped following. A person starts it again.

## Limits

- A question that opens on another Space can give no alert, because macOS does not list its window.
- Follow works only while Vetro is open and connected, because the Mac ends the watch with the Session. The alerts for a closed app cover approvals and prompts of macOS, and no followed window (`approval-alert-contract.md`).
- iOS stops Vetro some seconds after it leaves the screen. Until then, a question gives one local notice when alerts are on. The end of a job gives none.
- A job in a terminal shows its title, and a progress bar only when the app has one for Accessibility.
- A command of a terminal that asks for text needs the keyboard of the phone.
- Nobody followed a real export from another room yet. Row R6 of `first-day-device-walk.md` does this.

## Acceptance criteria

- Given a front window, then the phone follows it and shows its name and its progress [criterion:JOB-1].
- Given the end of the job or a question, then the person gets one alert [criterion:JOB-2].
- Given a question with buttons, then the phone shows the real buttons, and a tap presses only that button [criterion:JOB-3].
- Given a changed or closed question, then the Mac presses nothing and says so [criterion:JOB-4].
- Given a question that needs text, a password or a protected app, then the phone offers only Open [criterion:JOB-5].
- Given a press, then the log has a line before it, with no text of the question [criterion:JOB-6].
- Given a blocked Mac, then it presses nothing and sends no name [criterion:JOB-7].
- Given the messages, then each one keeps its bytes, its limits, its direction and bit 28 [criterion:JOB-8].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| JOB-1 | `job-progress`, `job-progress-no-number` | `Tests/AccessibilityReaderTests/JobReaderTests.swift` |
| JOB-1 | `client-job-follow`, `client-job-no-answer` | `apps/ClientAppleTests/ClientJobTests.swift` |
| JOB-1 | `host-job-stop`, `host-job-start-apart` | `apps/HostMacTests/HostJobTests.swift` |
| JOB-2 | `job-one-alert`, `job-signal` | `Tests/CoreProtocolTests/JobBoardTests.swift` |
| JOB-2 | `job-finished`, `job-not-finished`, `job-one-dialog`, `job-question-resets`, `job-not-visible`, `job-first-state`, `job-countdown`, `job-slow-countdown` | `Tests/AccessibilityReaderTests/JobTrackerTests.swift` |
| JOB-2 | `job-gone`, `job-focused-question`, `job-top-question`, `job-slow-windows`, `job-other-space` | `Tests/AccessibilityReaderTests/JobReaderTests.swift` |
| JOB-2 | `host-job-end` | `apps/HostMacTests/HostJobTests.swift` |
| JOB-2 | `client-job-reconnect`, `job-panel-approval`, `job-end-large-text` | `apps/ClientAppleTests/ClientJobTests.swift` |
| JOB-3 | `job-dialog`, `job-check-box`, `job-press-exact` | `Tests/AccessibilityReaderTests/JobReaderTests.swift` |
| JOB-3 | `job-offered-button`, `job-pressed-question` | `Tests/CoreProtocolTests/JobBoardTests.swift` |
| JOB-3 | `job-answer-sign` | `Tests/CoreProtocolTests/JobBoardTests.swift` |
| JOB-3 | `host-job-busy` | `apps/HostMacTests/HostJobTests.swift` |
| JOB-3 | `host-job-old-look` | `apps/HostMacTests/HostJobAnswerTests.swift` |
| JOB-3 | `client-job-once`, `client-job-late`, `job-panel-buttons` | `apps/ClientAppleTests/ClientJobTests.swift` |
| JOB-4 | `job-press-changed`, `job-press-below`, `job-press-new-question`, `job-press-limits` | `Tests/AccessibilityReaderTests/JobReaderTests.swift` |
| JOB-4 | `job-sign-age` | `Tests/CoreProtocolTests/JobBoardTests.swift` |
| JOB-4 | `host-job-changed`, `host-job-late-press` | `apps/HostMacTests/HostJobTests.swift` |
| JOB-4 | `host-job-old-sign`, `host-job-last-right`, `host-job-view-only` | `apps/HostMacTests/HostJobAnswerTests.swift` |
| JOB-4 | `client-job-sign`, `client-job-changed`, `client-job-buttons-back`, `job-answer-words` | `apps/ClientAppleTests/ClientJobTests.swift` |
| JOB-5 | `job-open-only`, `job-system-prompt` | `Tests/AccessibilityReaderTests/JobReaderTests.swift` |
| JOB-5 | `host-job-open` | `apps/HostMacTests/HostJobTests.swift` |
| JOB-5 | `job-panel-open` | `apps/ClientAppleTests/ClientJobTests.swift` |
| JOB-6 | `host-job-press` | `apps/HostMacTests/HostJobTests.swift` |
| JOB-6 | `host-job-log-apart`, `host-job-log-end` | `apps/HostMacTests/HostJobAnswerTests.swift` |
| JOB-7 | `host-job-blocked` | `apps/HostMacTests/HostJobTests.swift` |
| JOB-7 | `host-job-short-block` | `apps/HostMacTests/HostJobAnswerTests.swift` |
| JOB-7 | `job-no-names` | `Tests/AccessibilityReaderTests/JobTrackerTests.swift` |
| JOB-7 | `job-lost`, `job-new-choices` | `Tests/CoreProtocolTests/JobBoardTests.swift` |
| JOB-7 | `client-job-lost`, `client-job-rest` | `apps/ClientAppleTests/ClientJobTests.swift` |
| JOB-8 | `job-wire`, `job-limits`, `job-direction` | `Tests/CoreProtocolTests/JobProtocolTests.swift` |

## Formal model

`formal/JobPress.tla` has two questions, two taps and a block that comes and goes. It has these rules:

- No press goes to another question or to a blocked Mac. A block that came and went also stops the answer.
- No press occurs for a tap that is older than the limit.
- One tap gives one press at most.
- Each press has a log line before it.
- Each answer ends.
