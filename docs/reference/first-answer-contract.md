# The first address that answers

This contract gives the facts of issue #291.
A phone can know its Mac at more than one address: in local networks, over Tailscale and through a tunnel.
It finds the best address that answers now, and an old address costs almost no time.

## How the phone asks

- The phone asks its addresses at almost the same time (`OrderedRouteProbe.firstAnswer`). All local addresses start at once. The remote ones start 150 ms later, so a phone at home sends no question over the internet.
- A question is a short Noise handshake of its own kind (`ClientQuicTransport.probe`). It proves the key of the Mac and the key of the phone. It opens no Session, asks the owner nothing, and carries no one-time key and no pairing code.
- The order stays: the local network, then Tailscale, then a named tunnel, then a temporary tunnel. A better address holds back the others for 400 ms from its start. After that time, the best address that has answered wins.
- An address that fails holds back nothing. A better address that answers later still wins while no other one has answered.
- An address wins only when it answered. This also holds for the only remote address. So a silent Tailscale address does not win against a slow Mac at home.
- With one saved address, the phone asks nothing and connects.
- A saved address never leaves the search because of another device. A Mac that the phone sees in the local network is one more local address. The name and the fingerprint of such a record prove nothing.
- The phone compares no address by its name. A record and a saved address with the same name are two addresses, and each one gets its question (`SavedAddress`). So a stranger with the saved name hides no saved address. In a new network, the phone also finds a Mac whose name a person typed as its address.
- A saved name can have more than one IP address. The phone asks them one after the other, and each one gets an equal part of the time that remains. The connection of a reconnect and a quick action divide their 5 seconds in the same way. So a silent first one does not hide the Mac.
- Tailscale on the phone can need some seconds to start. A question and a connection wait up to 3 seconds for it. A phone with no Tailscale sign-in does not wait.
- Each question ends by itself: after 5 seconds for a local address and 15 seconds for a remote one. A quick Lock or Sleep uses 5 seconds for each address and 20 seconds for all of them. A reconnect uses 3 seconds.

## How the phone connects

- The phone opens one connection at a time, at the address that won. So the Mac gets one Session, and the owner sees one question at most.
- When this connection fails, the phone tries the addresses with no answer yet, one after the other. It skips each address that failed the question.
- A refusal of the real Mac inside the encrypted channel ends the search. The phone shows the reason and tries no other address. Such a refusal says that the Mac does not know the phone, serves another device, cannot read its devices or has another version. A quick Lock or Sleep then sends its request there and shows the exact reason.
- An answer outside the encrypted channel proves nothing. It ends only the question or the connection at this address. A refusal about Tailscale from the local network is such an answer.
- When each address fails, an answer of the Mac counts most, then a reason such as a missing sign-in, then silence (`ConnectionProblem.best`). A question that the phone cancelled itself gives no reason.

## Who uses the rule

- A connection by hand and a change of the Mac (`ClientRouteDialer.dialFirstAnswer`). After a wake, the phone connects directly at the address that answered the wake.
- A reconnect after a lost Session (`ClientRouteDialer.runFailoverCycle`). It starts each question 150 ms after the one before. When the Mac cannot read its devices, the phone stops this pass and tries again later.
- A quick Lock and a quick Sleep, also from a widget or Siri (`ShortPowerActionClient.sendPowerAction`). The request itself goes to one address at a time. `docs/reference/power-request-contract.md` says how it finds a Mac with a new address.
- A reading for the status widget (`HostStatusClient.readStatus`). The request goes to one address at a time, and all of it ends after 6 seconds.
- Pairing does not use the rule. A new phone cannot prove itself before the pairing, and its code goes to one address at a time.

## Limits

- A Mac in the local network that needs more than 400 ms for its answer loses to a remote address that answered before. The Session then runs over Tailscale or the tunnel, although both devices are at home.
- Away from home, the question at a remote address can cost time after the 400 ms. It starts at 150 ms, so its first 250 ms cost nothing. The table has the cost for the only remote address, and `first-answer-cost` holds the numbers with a clock of its own.
- With two remote addresses, a slow first question also costs the time of this question.
- After the question, a connection starts again at the first IP address of a name. A silent one there costs 5 more seconds for a connection by hand. For a reconnect or a quick action, it costs an equal part of 5 seconds.
- A connection uses only the first record with the fingerprint of the Mac, in the order of the names. A stranger with an earlier name can hide the record of the Mac in a new network. It hides no saved address. A quick action and the status of the widget ask each record.
- Nobody walked this with a real phone in another Wi-Fi yet.

## Cost of the question away from home

A question over Tailscale needs 3 round trips to the Mac. A question over Cloudflare needs 4 round trips to the edge of Cloudflare and 5 to the Mac.
The 3 and the 5 come from a real question through a delay of 100 ms and of 200 ms on one Mac. The 4 come from the start of two TLS connections and are not measured.
The network times are examples, not measurements.

| Remote address | Network time | Question | Extra time |
|---|---|---|---|
| Tailscale | 60 ms to the Mac | 180 ms | 0 ms |
| Tailscale over a slow relay | 150 ms | 450 ms | 200 ms |
| Cloudflare | 20 ms to its edge, 60 ms to the Mac | 380 ms | 130 ms |
| Cloudflare over a slow network | 50 ms and 150 ms | 950 ms | 700 ms |

Before this rule, a silent remote address cost 15 seconds at home.

## Formal model

- `formal/FirstAnswer.tla` has one local and two remote saved addresses, and one record of the local network. Each one can be the Mac, another device or silent. The record can be missing or can use the saved address as its name, and the Mac can refuse the phone.
- Three of its laws come from faults in earlier versions. An address wins only when it answered (`AnAddressWinsOnlyWhenItAnswered`). A saved address never leaves the search (`ASavedAddressStaysInTheSearch`). A record never leaves it because of its name (`AFoundRecordStaysInTheSearch`).

## Acceptance criteria

- Given a silent local address, then another address wins less than 1 second later than with no local address. The question at the only remote address costs what the table says [criterion:FIRST-ANSWER-1].
- Given a local address that answers, then it wins and the phone opens no second connection. A slow one still gets the connection when the other address fails or gives no answer [criterion:FIRST-ANSWER-2].
- Given a refusal of the real Mac, then the phone tries no other address and shows the reason [criterion:FIRST-ANSWER-3].
- Given a quick Lock or Sleep with a silent local address, then the request goes one time to the address that answers [criterion:FIRST-ANSWER-4].
- Given a pairing code or a one-time key, then no question carries it, and it goes to one address at a time [criterion:FIRST-ANSWER-5].
- Given a record with a saved address as its name, then both stay in the search. The phone connects at the one that is the Mac. A silent IP address of a saved name leaves time for the next one [criterion:FIRST-ANSWER-6].
- Given that no address connects, then the phone shows the reason that counts most. An answer with no proof is not a decision of the Mac, and a question that the phone cancelled gives no reason [criterion:FIRST-ANSWER-7].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| FIRST-ANSWER-1 | `first-answer-order`, `first-answer-cost` | `Tests/NetworkAdaptersTests/FirstAnswerTests.swift` |
| FIRST-ANSWER-1 | `first-answer-connection` | `apps/ClientAppleTests/FirstAnswerConnectionTests.swift` |
| FIRST-ANSWER-1 | `first-answer-tailscale-start`, `first-answer-no-sign-in` | `apps/ClientAppleTests/FirstAnswerConnectionTests.swift` |
| FIRST-ANSWER-2 | `first-answer-connection`, `first-answer-slow` | `apps/ClientAppleTests/FirstAnswerConnectionTests.swift` |
| FIRST-ANSWER-2 | `first-answer-silent-remote` | `Tests/NetworkAdaptersTests/FirstAnswerTests.swift` |
| FIRST-ANSWER-3 | `first-answer-refusal` | `Tests/NetworkAdaptersTests/FirstAnswerTests.swift` |
| FIRST-ANSWER-3 | `first-answer-refused`, `first-answer-reconnect` | `apps/ClientAppleTests/FirstAnswerConnectionTests.swift` |
| FIRST-ANSWER-4 | `first-answer-quick-action`, `first-answer-quick-slow`, `first-answer-quick-reason` | `Tests/NetworkAdaptersTests/QuickActionRouteTests.swift` |
| FIRST-ANSWER-5 | `first-answer-few`, `first-answer-code` | `Tests/NetworkAdaptersTests/FirstAnswerTests.swift` |
| FIRST-ANSWER-5 | `first-answer-pairing` | `apps/ClientAppleTests/FirstAnswerConnectionTests.swift` |
| FIRST-ANSWER-6 | `first-answer-same-name` | `Tests/NetworkAdaptersTests/FirstAnswerTests.swift` |
| FIRST-ANSWER-6 | `first-answer-stranger`, `first-answer-two-ips` | `apps/ClientAppleTests/FirstAnswerConnectionTests.swift` |
| FIRST-ANSWER-7 | `first-answer-forged`, `first-answer-cancelled` | `apps/ClientAppleTests/FirstAnswerConnectionTests.swift` |
