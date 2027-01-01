# Notes for App Review

This document holds the text for the field Notes of App Review Information in App Store Connect. The plan `docs/plans/first-day-journey.md` holds the decisions D24, D27 and D28.
Apple permits 4,000 bytes. `scripts/check-store-listing.py` counts them. The owner fills each mark `<...>` in App Store Connect and not in this file, because the repository is public. The contact goes into its own fields there.

## Text

```text
WHAT IT IS
Vetro shows and controls the user's own Mac from an iPhone or iPad. It mirrors the whole Mac screen (4.2.7). All Mac apps run on the Mac. Vetro is not a client for one service, not a cloud computer and not a store.

TRY IT WITH NO MAC (2 minutes)
1. Open Vetro. Tap Try a Sample Mac.
2. On iPhone, slide on the trackpad. On iPad, touch the Mac picture. Tap a task, type, scroll and drag a window.
3. Tap the microphone key of the keyboard and speak. On iPad, first pull the V button up. The words go into the page Trip Plan. If the speech file of Apple is missing, Vetro asks before the download.
4. Tap the V button for Touch, Split View and Keyboard. To leave, tap Sample Mac with the X at the top.
The sample is a drawing in the app, not a real Mac. It uses no connection of Vetro and no plan. Vetro offers it while no Mac is paired. Commands, Windows and This Mac open a page that lists what a real Mac adds.

TRY IT WITH A MAC (5 minutes)
You need a Mac with macOS 27 on the same Wi-Fi.
1. On the Mac, open https://vetro.comonad.co.uk/mac. Vetro for Mac is free, signed and notarized.
2. Follow its setup. It asks for Screen Recording, Accessibility and Local Network, and then shows a code.
3. On the iPhone, tap Scan the Code. A code lasts 2 minutes, then a new one appears.
4. The payment page opens. Buy in the sandbox. The Mac then opens.
The attached video shows a real iPhone, iPad and Mac.

ACCOUNTS
Vetro has no account and no login.

PURCHASES (Settings > Plan > See Prices, also with no Mac)
uk.co.comonad.vetro.personal.yearly: 1 year. A new subscriber first gets 3 free days. An Apple Account that had them before pays at once, and the page says "You pay ... today".
uk.co.comonad.vetro.personal.lifetime: one payment.
Both open the same functions. Pairing, Connection Check and the sample need no plan.

PERMISSIONS
Local Network: finds the Mac and connects to it. iOS asks after the first tap on Send to Mac or Scan the Code.
Camera: scans the code of the Mac.
Microphone: turns speech into text on the device, to type it on the Mac or to ask the Mac for a step. Vetro saves and sends no sound.
Face ID: opens Vetro when App Lock is on, unlocks the Mac, fills its password prompts and confirms actions on it.
Notifications: off until the user turns on Alerts From Your Macs.
The app has no background modes.

TAILSCALE AND CLOUDFLARE (optional, for use away from home)
Vetro is not a VPN (5.4). It adds no VPN profile and no Network Extension. It carries only its own connection to the user's Mac, and no traffic of other apps. The user first signs in to their own Tailscale account. The connection runs while Vetro is open. It also runs for a few seconds when Siri, Shortcuts or a widget locks a Mac, puts it to sleep or refreshes its status.

ASK AND APPROVALS
Ask is off until the user turns it on in Vetro for Mac, Settings, Ask. The user says or types a request. The Mac looks for the control on its own screen, and the user approves the step. Ask runs on the Mac. Vetro sends nothing to an AI service. Ask is complete. Its mark Beta tells the user that it can choose the wrong control. On the Mac, a user can connect an assistant such as Codex, which gets only what the user shares.
Approvals: the Mac asks about a command of a coding agent or a dialog of macOS, and the user answers on the phone. To see one, click Send at Test Request in Settings, Approvals.
Commands > Dictate to a Mac App types the user's words into the ChatGPT app on their Mac. The user sends them there. Vetro is not made by OpenAI.

ALSO
Free Up Space cleans the Mac, never the iPhone.
Siri, Shortcuts, widgets and Control Center open a paired Mac, lock it or put it to sleep. A Live Activity shows an open session.
With a real Mac also: sound, clipboard, files, photos, displays, game controllers and Apple Pencil.
Services: Apple StoreKit and iCloud (alerts). Optional: Tailscale and Cloudflare.
Tested on <DEVICES AND VERSIONS>.
```

## What needs a real Mac

- Pairing, the live picture, the sound, files, the clipboard, Ask, approvals, the unlock and each widget need a real Mac.
- The sample proves the pointer, touch, the keys, the scroll, the zoom, the layout and dictation. It proves no connection.

## Before the submission

- Film the video with a second camera and with the final build. A screen recording is not sufficient for an app that needs hardware. Add the file to the field Attachment of App Review Information. When the file is too large, put a link with no public listing into the text.
- Publish Vetro for Mac 1.0.0 first, because the address `/mac` gives the newest release.
- Set the Support URL to `https://vetro.comonad.co.uk/support` in each language. The page `/guides` links to the self-build guide, and the store page must not lead there (Guideline 3.1.1).
- Put version 1.0, the yearly plan and the one-time plan into one submission. Apple asks for this with the first purchases of an app.
- Remove a line when its function is not in the build. A function that is in the build and not in the notes is a reason for a rejection (Guideline 2.3.1).
- The texts for the store page are in `scripts/release-media/store-listing/`, one file for each language.

## After the approval

- Wait until the App Store page is public. This can take 24 hours. On an iPhone with a normal Apple Account, install the app from the store, look at both prices and make one real purchase. Only then set `phoneRelease` in `apps/website/src/lib/phone-release.ts` to `"app-store"`. The website then describes the iPhone and iPad app of version 1.0 and says that it is on the App Store.
- Do not change it together with the release of Vetro for Mac. Until the page is public, people with the beta on their phone read the texts of the beta.
- The website has no link to the App Store page, and its forms for the waiting list stay. They need their own change.
