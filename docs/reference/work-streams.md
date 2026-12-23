# Work Streams

This page groups the open tickets, so that more than one person or session can work at the same time.
Each ticket has one `stream:` label on GitHub. The label is the source of truth for the group.
Each row is one pull request. Work goes from the top row to the bottom row in a stream.

## First, two changes that remove waits

| Change | Why |
|---|---|
| Reserve feature bits 13 to 24 and tags 51 to 90 in ADR 0011 for all planned messages | Eleven planned functions need new messages. Without a list, two streams take the same number |
| Split the iPhone CI job (`#259`) | One run takes about 40 minutes |

## Streams that run in parallel

| Stream | Pull requests in order | Main files |
|---|---|---|
| `interface` | 1. `#237` `#238` `#239` `#264` `#267`. 2. `#242` `#260`. 3. `#240` `#241` `#262` `#265`. 4. `#159` `#160` `#161` `#166` `#253` `#254`. 5. `#252` | `apps/ClientApple/UI`, `Layout`, `State` |
| `security` | 1. `#135` `#136` `#137`. 2. `#134` `#144`. 3. `#214` `#215` `#224`. 4. `#212` `#213` `#222` `#223`. 5. `#211` `#217` `#219` `#220` `#221` `#225`. 6. `#146` `#210` `#218`. 7. `#139` `#143` `#209`. 8. `#140` `#141` `#149` | `Sources/NetworkAdapters`, `Sources/CryptoNoise`, `Security` and `Intents` folders |
| `mac tools` | 1. `#216` `#261`. 2. `#251`. 3. `#145` `#147` `#244`. 4. `#243`. 5. `#250`. 6. `#162` `#255`. 7. `#167` `#168` `#249` | `apps/HostMac/Care`, `Power`, `Productivity` |
| `devices` | 1. `#106`. 2. `#247`. 3. `#142`. 4. `#163` `#164` `#165`. 5. `#248` | `scripts`, `Sources/InputEngine`, release workflow |
| `alerts` | 1. `#199`. 2. `#257`. 3. `#245`. 4. `#246`. 5. `#266`. 6. `#200` | New alert code in the Host and the Client |

The five streams hold 71 tickets in 31 pull requests. `v1.0` ships when all five are complete (`index D35`).

## Work for the owner

- `owner walk` before the new interface. `#10`, `#24`, `#31`, `#39` and `#70` in one walk. `#14`, `#48` and `#49` in a second walk.
- `owner walk` after `#237`. `#19`, `#53`, `#54`, `#56`, `#61` and `#169`, because the new interface changes these screens.
- `#103` waits for an Apple grant.
- `release`. `#16`, `#17`, `#196`, `#197`, `#198`, `#258` and `#259`.
- `later`. `#18`, `#20`, `#62`, `#170`, `#171`, `#172`, `#173`, `#256` and `#263`. These come after `v1.0`.

## Rules between streams

- `#257` uses the input reasons of `#238`, so `#238` merges first.
- `#251` builds the reader of the Mac screen. `#260`, `#250`, `#245` and `#266` use it, so `#251` merges before them.
- `#266` uses the approval message of `#246`, so `#246` merges first.
- `#216` and `#222` change the same Host file. `#216` merges first.
- `#200` waits for `#106` and for the fixes of `#212`, `#213`, `#215`, `#222` and `#223`.
- `alerts` and `devices` need the Apple profile of `B18/S3`.
- 33 of the last 40 commits changed `.astack/matrix.json`. The person who merges resolves that file, and each stream adds only its own rows.
- One session builds on the Mac of the owner at a time. The other streams use CI for full builds.
