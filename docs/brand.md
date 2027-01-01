# Vetro brand and optical language

Vetro means glass in Italian.
The visual language bends light rather than blurring what sits behind it.
Blur has one job. It hides a Mac picture that is not live, while nobody looks at Vetro or while Vetro looks for the Mac again (ADR 0034).
Every surface stays clear in the face, displaces what sits behind it, and shows colour only at a cut edge.

## Vetro mark

The mark is two flat panes that lean into a V. It is drawn on a 512 grid. One path, nonzero fill, no transform.

- Left pane. Your Mac. Always solid.
- Right pane. Your iPhone or iPad. Only this pane refracts.
- Lean. 25.9 degrees from vertical on both panes (`64deg` in CSS gradients).
- Seam. 32 of 512 units (`1/16`), representing the encrypted boundary.
- Refraction. Index `n = 1.47`, with lateral shift `0.157` times pane thickness.
- Edge light. 1 px on UI and 2 px on hero art (`#2F6FE4` to `#BFE4FF` to `#FFA95E`). Never use it as a fill or on text. In the apps it has 4 places: the step plate, the code tile, the phone of the way drawing and the success moment.

### Master

[docs/assets/vetro-mark.svg](assets/vetro-mark.svg) is the master. The glyph is white on a transparent background. Use it at 32 px and above.

[docs/assets/vetro-mark-ink.svg](assets/vetro-mark-ink.svg) is the same drawing in `#171717`, for light backgrounds. [docs/assets/vetro-mark-current.svg](assets/vetro-mark-current.svg) uses `currentColor`. [docs/assets/vetro-mark.png](assets/vetro-mark.png) is a 1024 px render of the white master.

### 16 px master

[docs/assets/vetro-mark-16.svg](assets/vetro-mark-16.svg) is a taller, steeper drawing with a wider seam. [docs/assets/vetro-mark-16-ink.svg](assets/vetro-mark-16-ink.svg) is the same drawing in `#171717`.

Use this drawing only at 16 px and 32 px. The website favicon and the 16 px and 32 px macOS icons use it. Above 32 px, the Host icon uses the large drawing on the macOS tile.

### Glass hero

[docs/assets/vetro-mark-glass-hero.svg](assets/vetro-mark-glass-hero.svg) is the master with the right pane at 55% white. Use it only on a solid dark field, above about 128 px. It is not the master, the favicon, or an app icon. On a flat colour, drop the 55% and use the master: the seam keeps the two panes apart.

### Minimum size

16 px, and only with the 16 px master. Do not draw the large master at 32 px or below.

## Semantic colours

Colour has two jobs across Web, iPhone, iPad, and Mac.

- **Cobalt** (`#2F6FE4` fill, `#1B46C8` pressed and light text, `#8AAEFF` dark text). Navigate, connect, and live routes.
- **Copper** (`#B9500F` fill, `#8F3C09` pressed, `#994309` light text, `#FFA95E` dark text). Human hand actions such as click, Approve, Do It, and Ask frames. Never decorative.

Body text on Cobalt (`4.65:1`) and Copper (`4.98:1`) must use pure `#FFFFFF`.

Copper fills a button only when the click lets the Mac act now, or gives a standing right to act. Cobalt fills the one next step. A page has one filled button.
A refusal such as Deny is an equal answer, so it uses `textPrimary` and not the colour of a link.
`apps/SharedTests/ConsentButtonTests.swift` names each Copper button of both apps.

## Cross-platform palette

All text tokens meet WCAG AA (`>= 5.10:1`) on canvas, card, badge, and bar button surfaces in both appearances.
This table is the source. `apps/Shared/KitPalette.swift` holds the same values for both apps, and `globals.css` holds them for the website. A test on each side reads this table.
`textReady` is for the apps only. A warning and an approval have different colours: `textCaution` says that something needs care, and `textConsent` says that your hand decides.

| Token | Light | Dark |
|---|---|---|
| `canvas` | `#F4F3EF` | `#0C0D10` |
| `card` | `#FFFFFF` | `#1A1B20` |
| `divider` | `#DEDCD5` | `#2E3138` |
| `badge` | `#E9E7E1` | `#2C2E35` |
| `barButton` | `#FFFFFF` | `#282A31` |
| `textPrimary`, `textBarGlyph` | `#16171A` | `#F4F3F0` |
| `textSecondary` | `#5B5D64` | `#A1A4AC` |
| `textBadge` | `#3F4147` | `#D2D3D6` |
| `textAction` | `#1B46C8` | `#8AAEFF` |
| `textConsent` | `#994309` | `#FFA95E` |
| `textReady` | `#1A6C39` | `#6FCF8E` |
| `textCaution` | `#835200` | `#FEC85A` |
| `textDestructive` | `#B8261C` | `#FF7F75` |

### Web obsidian stage

Always dark product showcase bands use `#08090B`, `#121317`, and `#1B1D22` with `#292B32` hairlines.
Text uses `#F5F4F1`, `#A3A7B0`, Cobalt `#8AAEFF`, and Copper `#FFA95E` (minimum `6.99:1`).

## The way to the Mac

The ways have the names Wi-Fi, Tailscale and Cloudflare, in this order. `CONTEXT.md` has the table.
One drawing shows them. The solid Mac is at the left and the clear phone is at the right. A house goes around both for Wi-Fi, and around the Mac only for the two other ways.
The line is Cobalt when the way works, dotted when it is not set up, and has a gap when it is broken. Do not draw a lock on the line, because the encryption goes from end to end.

## Typography and shape

- **Web**. Display uses Archivo with its width axis (`wdth`), paired with Geist Sans for body text and Geist Mono for technical data.
- **Apple apps**. Use SF Pro text styles, SF Mono for commands and keys, and monospaced digits for timers and sizes.
- **Text roles in the apps**. `KitType` has 7 roles: moment, question, section, row, detail, note and data. A page has one moment at most. The payment page does not use them, because its prices are the largest texts.
- **Steps**. A step has the number 01, 02, 03 in SF Mono, in Cobalt for the present step. A done step has a check mark.
- **Radii**. Web uses 20 px outer and 12 px inner. iOS and iPadOS use 26 pt outer, 18 pt for a tile, 12 pt inner and 8 pt small. macOS uses 12, 8 and 5 pt. A panel that floats over other content uses 23 pt. All corners are continuous.
- **Motion**. 0.18 s for a press or a choice, and 0.52 s for a part of a page. Both use the curve `0.16, 1, 0.3, 1`. A part under a finger uses a spring of 0.3 s. Nothing moves with Reduce Motion.
- **Icons**. The iOS icon and macOS tile use `#0a0a0a`. The favicon tile uses `#000`.

## Words

Vetro speaks to one person, in short and friendly sentences. The rules apply to the apps and the website.

- **You and your**. The Mac says “your iPhone” or “your phone”. The iPhone and iPad app says “your Mac”. It calls the device in the hand “this device”, because the same words are on both.
- **Short forms**. Use “can’t”, “isn’t”, “didn’t” and “once”. Do not use “cannot”, “did not” or “one time” on a screen.
- **Headlines**. A moment is a sentence and ends with a full stop. A button, a row and the name of a page use title case and have no full stop.
- **Dots**. Use the one character “…” when a button opens more questions or when work is in progress.
- **A problem**. Say what happened first. Then give one step that helps, as a button when there is one.

Formal documents keep simplified technical English. A document that quotes a screen uses the exact words of the screen.
