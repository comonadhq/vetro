# The first messages of a connection

This contract gives the facts of issues #139, #143, #149 and #221.
A Host reads these messages before it knows the Client, so each one has a limit.
A Client reads the answers before it knows the Host, so it trusts only an answer inside the Noise channel.

## Who can stop a pairing

- A decision of the Host goes to the Client inside the Noise channel, as soon as the channel exists. The decisions are: device not paired, Host busy, code replaced, digits refused, temporary tunnel refused, device not saved and Tailscale account refused (`NetworkAdapterError.isDecisionOfTheHost`).
- A decision that a Client reads outside the Noise channel can come from any device on the network. The Client then tries the next address, also the next address of the same name (`Sources/NetworkAdapters/NetworkAdapterError.swift`, `apps/ClientApple/Pairing/QRScannerAdapter.swift`).
- After the person sees the digits of a manual pairing, the Client tries no other address. So the owner gets one question.
- The Host uses up a code only for a Client that proves the secret of the code. A device that copies the first message cannot use the code up (`HostSessionArbiter.spend`).
- A code that asks for digits answers 16 first messages at most. This holds for typed details and for a temporary tunnel. When the last answer gets no confirmation, the code ends, and Pair Device shows the next one. A code that a phone proved stays until its pairing ends (`PairingRegistry.takeDigitAnswer`).
- The QR code of the local network and of Tailscale asks for no digits, so it has no such limit. A device that copies its first message cannot end it.
- Without the Noise channel, the Host can only say that a code is old, that a message is damaged or that the Tailscale check failed. An answer about the Tailscale check counts only over Tailscale. On the local network, it is only a failed route (`NetworkAdapterError.heard(over:)`). The Host runs 8 quick actions at the same time. A quick action takes its place only after the confirmation of the Client, and the next one gets Host busy inside the Noise channel (`docs/adr/0012-short-noise-power-action.md`).
- When the Host itself ends a connection, for example during an update of the Mac app, it sends no answer. The Client then knows only that the Mac did not answer, and it can try again (`HostSessionArbiter.sendUnverifiedRejection(of:on:)`).
- A pairing over QUIC waits 10 seconds for each answer of the Host. A connection of a paired Client keeps its own limit. An address that stays silent then gives way to the next one. The question to the owner keeps its own limit of 130 seconds (`docs/reference/b03-s2-cloudflare-contract.md`).

## Limits before the Host knows the Client

- Each listener holds at most 32 connections that did not finish the handshake. The Host closes the next one before it starts it (`Sources/NetworkAdapters/HostQuicServer.swift`, `Sources/NetworkAdapters/HostDualWebSocketServer.swift`).
- An HTTP request has at most 16 KiB, and the Host reads no byte after the limit (`Sources/NetworkAdapters/LoopbackWebSocketStream.swift`).
- The first message has at most 65,554 bytes, the confirmation 128 bytes and a quick action 256 bytes.
- While the owner decides, the Host reads one message of 64 KiB at most over a tunnel. A larger one ends the question. Over QUIC, the Host reads nothing until the owner decides.
- Each step has a time limit. The Host stores nothing for a device that is not paired.

## Limit for the first message of a Session

- After the handshake, the Client sends its first message of the Session. The Host waits 15 seconds for it and then ends the Session (`Sources/NetworkAdapters/HostSessionArbiter+FirstSessionMessage.swift`).
- The limit is the same on the local network, over Tailscale and over both tunnels. It starts when the Host begins to read the Session.
- Without this limit, a device between the two sides was able to pass on a real connection and then stay silent. It kept the place of the Client.
- The limit does not stop a device that also passes the first message. Over a tunnel, the heartbeat then ends the Session, also when an older Session came back. Over QUIC, the idle limit sees only the outer connection, so nothing ends the Session while the device keeps that connection open.
- A Session with its first message has no such limit. The approval of an unlock comes after that message, so this limit does not end it. The approval keeps its own limit of 30 seconds (`docs/reference/b18-s4-biometric-unlock-contract.md`).
- A Client that locks during its connection closes it. It does not hold the connection for the unlock of App Lock.
- When a new connection of the same Client fails, the Host can bring the older Session back. The limit of the older Session still counts.
- An older Session can lose its place before the Host reads it, also while the Mac app learns of the new Session. The Host then waits for the new connection and reads the older Session when it comes back.

## Life of a pairing code

- A code lives 120 seconds on the wall clock and on the monotonic clock (`Sources/NetworkAdapters/PairingRegistry.swift`). It ends when one of the two says so. A clock that goes back does not make a code live longer.
- The monotonic clock also counts the time while the Mac sleeps.
- The time for the owner to answer, the renewal of the code and the countdown on the Mac use the same rule. The renewal reads both clocks each second. The question to the owner reads both clocks one time, when it starts, and then keeps that time.

## Strict parsers

- A pairing code has each field one time, and no user, password, port, fragment or path. A single slash after `pair` is fine, because some apps add it to a link.
- The Client reads the version first. So a code of a later version still asks the person to update Vetro.
- A single unknown field is fine.
- An address in a code has only a host and a port, and no user, query, fragment or path. This also holds for an address with no scheme and for an address that a person types (`apps/ClientApple/Pairing/QRScannerAdapter.swift`).
- The address of a temporary tunnel is a full host name with valid parts before `.trycloudflare.com` (`Sources/TransportCore/EndpointProfile.swift`).
- The sign-in of Cloudflare Access opens only for a plain host name. Its answer has one nonce and one token (`apps/ClientApple/Security/CloudflareAccessWebSignIn.swift`).

## Formal model

- `formal/FirstMessageSafety.tla` has a pairing over two addresses, a device that forges answers, a code with two clocks and a clock that goes back.
- `formal/FirstSessionMessage.tla` has a Session with its limit, a late first message, a late first read and a new connection that fails.

## Limit for answers that wait

- A paired device can send questions and read no answer. The Host cannot send then, so each answer waits. A write that does not end closes the Session after 15 seconds.
- The Host takes the messages of a device one after the other. It takes the next one only when the answer to the one before is out. At most 256 messages wait before that point, and one more ends the Session.
- Some answers do not stop the next message. Each of these has its own limit:

| Question | Limit |
|---|---|
| Heartbeat | One answer is on its way and one waits. A newer answer replaces the one that waits (`HostSessionArbiter.sendHeartbeatPong`). |
| `ping` for held inputs | The same rule (`NewestWork`). |
| End of a hold, state of the iPhone Simulator, apps that listen, result of Leave the Field | The same rule, for each kind and each Session (`SessionAnswers`). |
| Search for menu commands | One search runs or sends its answer, and one waits. A newer search replaces it (`NewestWork`). |
| Answer to a question of a followed window | One answer presses. The Host refuses each other answer in that time at once, and it presses none of them later. While a result is on its way, one answer waits, and a newer answer replaces it (`HostSessionController.takeJobAnswer`). |
| Ask | One task runs. A new request stops it, and a read that waits then reads nothing (`AccessibilityReader.readScreen`). |
| State of a followed window and prompts of macOS | One loop sends its next message only after the one before. |
| Parts of a file | At most 16 parts wait. One more stops the file. |
| Update of the Host | One request runs. The next check starts only when the answers before it are out. |
| Clipboard text or notice | One message is on its way. The next one has the newest copy. |
| Clipboard image | One image is on its way, and only the newest one waits (`NewestWork`). |
| Scan for Free Up Space | One scan runs or sends, and only the newest one waits (`NewestWork`). |
| Remove App | The list of apps or one preview works or sends its answer, and only the newest request waits (`NewestWork`). |
| Open apps | One list is on its way, and only the newest request waits (`NewestWork`). |
| Quit of an app | One request for each app of the list. A repeated Quit for the same app gets no second answer. |
| Windows and Arrange Windows | One of each is on its way, and one of each waits (`NewestWork`). |
| Black Screens | One choice works or sends its answer, and only the newest one waits (`NewestWork`). |
| Kind of the thing under a finger | One question works or sends its answer, and only the newest one waits (`NewestWork`). A new question ends the one before. |
| Resources | One loop sends its next message only after the one before. |

- `NewestWork` never stops the work that runs. When a new request makes the old one useless, the old work needs its own task, and the new request cancels it. The kind of the thing under a finger does this.
- A list of apps can end the consent for the microphone. When a newer list replaces it, the newer one ends the consent too.
- The Client counts the signs of a hold that got no answer. After 4 of them it ends the hold, so no more signs wait.
- A normal Client has one open heartbeat question at a time, so it loses no answer and the measured time stays correct.
- Messages about a change of the Mac, such as another front app, have no own limit. They come only as fast as the Mac changes, and the 15 seconds also end them.

## Acceptance criteria

- Given a forged answer or a copied first message, then the pairing uses the next address with the same code [criterion:FIRST-MSG-1].
- Given a decision of the Host after the Noise channel exists, then the Client gets it inside the channel [criterion:FIRST-MSG-2].
- Given an address that never answers, then the pairing leaves it after 10 seconds [criterion:FIRST-MSG-3].
- Given a request or a message over its limit, then the Host stops to read it and ends the connection [criterion:FIRST-MSG-4].
- Given a clock that goes back, then a code, the question to the owner and the countdown keep their time [criterion:FIRST-MSG-5].
- Given a code, an address or a sign-in answer with a second meaning, then the Client refuses it [criterion:FIRST-MSG-6].
- Given a Session with no first message, then the Host ends it after 15 seconds on each transport. After the first message, this limit ends no Session [criterion:FIRST-MSG-7].
- Given a Mac that updates, then a second device gets 0 rejection codes over QUIC and over Cloudflare [criterion:FIRST-MSG-8].
- Given a device that reads nothing, then at most 2 answers of each kind wait. A device that reads gets each heartbeat answer [criterion:FIRST-MSG-9].
- Given a code that needs digits, then it ends after 16 answers with no confirmation, and the Mac shows a new code [criterion:FIRST-MSG-10].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| FIRST-MSG-1 | `forged-rejection-is-a-route`, `tunnel-answer-outside`, `tailscale-answer-outside` | `Tests/NetworkAdaptersTests/ForgedRejectionTests.swift` |
| FIRST-MSG-1 | `forged-rejection-next`, `forged-first-address` | `apps/ClientAppleTests/ClientPairingTests+ForgedRejection.swift` |
| FIRST-MSG-1 | `tailscale-answer-on-phone`, `tailscale-answer-reconnect` | `apps/ClientAppleTests/TailscaleAnswerRouteTests.swift` |
| FIRST-MSG-1 | `mac-check-forged-tailscale` | `apps/ClientAppleTests/MacCheckTests.swift` |
| FIRST-MSG-1 | `pairing-code-needs-proof`, `pairing-digit-proved` | `Tests/NetworkAdaptersTests/PairingCodeLifeTests.swift` |
| FIRST-MSG-2 | `host-decision-is-signed` | `Tests/NetworkAdaptersTests/ForgedRejectionTests.swift` |
| FIRST-MSG-3 | `silent-address-ends` | `Tests/NetworkAdaptersTests/ForgedRejectionTests.swift` |
| FIRST-MSG-4 | `http-request-limit`, `approval-message-limit` | `Tests/NetworkAdaptersTests/FirstMessageLimitTests.swift` |
| FIRST-MSG-4 | `short-power-preauth-frame-bounds`, `short-power-unauth-connection-cap` | `Tests/NetworkAdaptersTests/ShortNoisePowerActionDoSBoundsTests.swift` |
| FIRST-MSG-5 | `pairing-code-both-clocks`, `approval-clock-step` | `Tests/NetworkAdaptersTests/PairingCodeLifeTests.swift` |
| FIRST-MSG-5 | `host-code-clock-step`, `host-code-clock-forward` | `apps/HostMacTests/HostPairingCodeClockTests.swift` |
| FIRST-MSG-6 | `pairing-code-strict` | `Tests/CryptoNoiseTests/PairingPayloadV2Tests.swift` |
| FIRST-MSG-6 | `quick-tunnel-host-strict` | `Tests/TransportCoreTests/FailoverPlannerTests.swift` |
| FIRST-MSG-6 | `code-address-strict`, `typed-address-strict` | `apps/ClientAppleTests/ClientPairingTests+StrictAddress.swift` |
| FIRST-MSG-6 | `sign-in-host-strict`, `sign-in-answer-strict` | `apps/ClientAppleTests/CloudflareSignInParserTests.swift` |
| FIRST-MSG-7 | `silent-session-ends`, `late-hello-stays`, `silent-session-back`, `unread-session-back`, `heartbeat-comes-back` | `Tests/NetworkAdaptersTests/FirstSessionMessageTests.swift` |
| FIRST-MSG-7 | `locked-phone-closes` | `apps/ClientAppleTests/LockDuringConnectionTests.swift` |
| FIRST-MSG-8 | `update-names-no-reason` | `Tests/NetworkAdaptersTests/ForgedRejectionTests.swift` |
| FIRST-MSG-10 | `pairing-digit-answers`, `pairing-digit-answers-together` | `Tests/NetworkAdaptersTests/PairingCodeLifeTests.swift` |
| FIRST-MSG-9 | `heartbeat-answer-limit`, `heartbeat-answer-each` | `Tests/NetworkAdaptersTests/HeartbeatAnswerTests.swift` |
| FIRST-MSG-9 | `menu-search-replaced` | `Tests/AccessibilityReaderTests/AccessibilityReaderTests.swift` |
| FIRST-MSG-9 | `host-newest-answer`, `host-let-go-newest`, `host-answers-session` | `apps/HostMacTests/HostNewestAnswerTests.swift` |
| FIRST-MSG-9 | `host-leave-one-waits` | `apps/HostMacTests/HostLeaveFieldTests.swift` |
| FIRST-MSG-9 | `host-mic-newest` | `apps/HostMacTests/HostMicrophoneTests.swift` |
| FIRST-MSG-9 | `host-menu-one-waits` | `apps/HostMacTests/HostMenuCommandTests.swift` |
| FIRST-MSG-9 | `host-job-one-waits` | `apps/HostMacTests/HostJobAnswerTests.swift` |
| FIRST-MSG-9 | `ask-read-replaced` | `Tests/AccessibilityReaderTests/ScreenReaderTests.swift` |
| FIRST-MSG-9 | `host-clipboard-one-waits` | `apps/HostMacTests/HostClipboardAndShortcutTests.swift` |
| FIRST-MSG-9 | `host-update-one-waits` | `apps/HostMacTests/HostUpdateAnswerTests.swift` |
| FIRST-MSG-9 | `answers-newest-work`, `answers-scan`, `answers-windows` | `apps/HostMacTests/HostWaitingAnswersTests.swift` |
| FIRST-MSG-9 | `answers-open-apps` | `apps/HostMacTests/HostOpenAppsTests.swift` |
| FIRST-MSG-9 | `host-clipboard-image-one-waits` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| FIRST-MSG-9 | `host-black-one-waits` | `apps/HostMacTests/HostBlackScreensSwitchTests.swift` |
| FIRST-MSG-9 | `host-kind-one-waits` | `apps/HostMacTests/HostPointKindTests.swift` |
| FIRST-MSG-9 | `uninstall-one-waits` | `apps/HostMacTests/HostUninstallWaitingTests.swift` |
