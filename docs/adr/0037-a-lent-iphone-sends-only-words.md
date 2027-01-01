# 0037. A lent iPhone sends only words, on a line that is not a Session

Status: Accepted
Date: 2026-12-31
Ticket: none
Supersedes: none
Amends: 0012, 0029, 0033

## Context

A person at the Mac can use an iPhone as the microphone of Ask. macOS can do this with a locked iPhone near the Mac. It cannot do this with an open Vetro app.

A Session is too much for this. It closes Ask on the Mac, starts a picture and can send input. It also locks out an iPad that controls the Mac.

## Decisions

### D1. A Word Line is a new kind of Noise connection

`HandshakeWireMode.wordLine` (`0x06`) has the framing of the short modes of ADR 0012. The sealed kind is `vetro-words-v1`, and the match is exact. The tags are `vetro-words-confirm-v1` and `vetro-words-ready-v11`.

The Host knows the use from the first byte, and the confirmation of the Client proves it. No Session starts, so Ask stays open and the present rules of a Session stay as they are.

### D2. The line can carry only words and a short state

The codec is closed. It knows no message for input, picture, files, power or approval. So no list of refusals can have a hole. No sound is on the line, because the speech becomes text on the Client.

### D3. One line, and each closer of the Host ends it

One line is open at a time. The same Client replaces its own line, and its own Session ends first. A second Client gets `hostBusy`. A removed device, a stopped listener, an update and a change of Tailscale end the line at once. Each frame checks the Client again. A side that hears nothing for 6 seconds ends the line.

### D4. The line uses the local network and Tailscale

A Cloudflare Tunnel gets no line. A person who sits at the Mac does not need one.

### D5. Words of a phone always wait for a hand on the Mac

This also holds with the setting for destructive steps only (ADR 0033 D9). The lock stays for the full request, also after the phone goes. It ends with a new request that the person types, or that they speak into the microphone of the Mac. A Return on words that the phone said is no new request.

### D6. The microphone is open only while its page is open

The tap on Use as Microphone is the consent, and iOS asks after the Mac answered. The Mac can end the line or move to the next sentence. It can never open the microphone. There is no background mode.

### D7. The part ships only after a test on real devices

The build condition is `VETRO_WORD_LINE`. It is on in Debug and off in Release. `scripts/verify-client-release-archive.sh` fails when a store build has a part of it.

## Domain and effects

Terms. Host, Client, Session, Word Line, Lent Microphone, Vetro Plan

```domain
context Protocol
agg  MacWordLine @ Sources/CoreProtocol/WordLineRules.swift: MacWordLine
agg  PhoneWordLine @ Sources/CoreProtocol/WordLineRules.swift: PhoneWordLine
inv  WL1 PhoneWordLine: only a tap with an open page opens the microphone
inv  WL2 MacWordLine: no word acts in a block or during a control Session
inv  WL3 MacWordLine: words approve no step
step hear : PhoneWords -> News
law  L1 WL1 no microphone is open with no page   check: tla WordLine.NoMicrophoneWithNoPage
law  L2 WL2 no word acts in a block or during a Session   check: tla WordLine.NoWordActsInABlockOrASession
law  L3 WL3 words approve nothing   check: tla WordLine.WordsApproveNothing
```

## Consequences

- A paired phone can open the Ask bar on the Mac and put words into it. The bar takes no keyboard focus, and it names the phone.
- Lending needs the Vetro Plan, as a Session does (ADR 0014).
- An older Host refuses the mode. The present probe proves its key, so the Client can say that Vetro for Mac needs an update.
- A person with only a Cloudflare Tunnel cannot use the line.

## Alternatives considered

- A Session with a use that the Host reads from the first message. Rejected because each present and later function must then refuse it one by one.
- The sound of the phone in the audio lane. Rejected for Ask, because words are sufficient and show less of the person.
- A feature bit. Rejected because no Session uses the line, and the probe already finds an older Host.
