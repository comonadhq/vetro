# B22/S1 Photos and Images Contract

This document gives the rules for photos and videos that go to the Mac (`#162`) and for images in the clipboard (`#255`).
`docs/reference/b05-s2-audio-filedrop-lanes-contract.md` holds the file transfer. `docs/reference/b05-s3-dictation-clipboard-shortcuts-contract.md` holds the clipboard for text. ADR 0011 holds the bytes.

## Photos and videos

- Send Photos in This Mac opens the photo picker of iOS. The picker needs no permission for the photo library, and Vetro sees only the selected items.
- A person selects up to 20 items. They go one after the other, in the order of the selection (`apps/ClientApple/State/WorkspaceStore+Photos.swift`).
- Each item keeps its present format. Vetro takes RAW first, then HEIC, PNG and JPEG. A Live Photo goes as one photo and one video.
- An edited photo arrives with its changes, because iOS gives only this version without a permission.
- The file has the name from the photo library when iOS gives one. Vetro replaces the characters that a Mac file name cannot have.
- iOS first gives the item to Vetro, and the sheet shows this progress. For an item that is only in iCloud, this is the download.
- Cancel stops this step, the transfer and each later item. It works in the sheet, in the message at the top and in This Mac.
- A download that ends after Cancel changes nothing and leaves no file. The next photos do not wait for it.
- When the Mac already checks a photo, Cancel waits for the answer, so the sheet never says Cancelled for a saved photo.
- Vetro loads, sends and deletes one item at a time, and it reads the file in small parts.
- Each item belongs to the Session of the tap. When the Session ends or changes, the item goes to no other Mac.
- The sheet shows each item with its state. View-Only, a lost Session and Cancel end all items. A refused item ends only itself.
- App Lock hides the sheet, and the items go on while iOS runs Vetro, because the person approved them before the lock. The sheet shows again after the unlock.
- When the Mac gives no answer for the photo of a Live Photo, the video does not go, and the sheet shows a failure.
- When the person closed the sheet and an item failed, the sheet opens again at the end. This is also true when the Session ends.
- When the Session ends while the Mac checks a photo, the sheet says that the Mac possibly has it.
- A file, the photos and a clipboard image never go at the same time.
- A failed item says what happened and gives one next step. Try Again sends each failed item one more time. It shows only while the Mac of these photos is connected. A cancelled item, an item over the limit and an item that can be on the Mac already do not go again.

## Large files

- A file, a photo or a video has 2 GB at most. With an older Vetro on the Mac, the limit is 100 MB, and the phone names the update (`FileByteCount.maximum(for:)` in `Sources/CoreProtocol/BulkFrame.swift`).
- The phone reads a file in parts of 16 KB, and the Mac writes each part to the disk. 128 KB at most are on the way, so the memory of both apps stays flat.
- The phone calculates the checksum in parts of 1 MB before the start. Cancel works during this step too.
- Before the first byte, the Mac looks at its free space. After a file of up to 100 MB, 500 MB must stay free. After a larger file, 5 GB must stay free (`DownloadSpace` in `apps/HostMac/FileDrop/LocalDownloadsStaging.swift`).
- With too little space, the phone names the missing size and offers Free Up Space. The photos show again after it.
- While a panel for an answer is open, no photo page shows. Review keeps the list of the items, and the page comes back when no such panel is open.
- For a file of 10 MB or more, the phone measures the round trip before the start. When the transfer needs a minute or more, the phone says the shortest possible time. After an earlier transfer to the same Mac over the same kind of route, it uses the lower one of the two speeds.
- During the transfer, the phone shows the size and the time that remains, from the speed of the last 10 seconds. The clock starts with the first answer of the Mac. After a stall of 5 seconds, the phone measures again and keeps the last speed until then.
- A file that loses its Session says so after the next connection. The photos do the same in their sheet.
- After Cancel, a lost Session or a refusal, no part stays on the Mac. After a crash of the Mac app, the next start removes the old part. The Mac looks only when a part was open, so macOS shows no question about Downloads at the start. When the disk is away, the Mac looks again at the next start.

## A locked Mac and received files

- A locked Mac takes no file and no clipboard from the phone, also when the lock comes in the middle of a transfer. The phone says that the Mac is locked and what to do next.
- Without this rule, a stranger with the phone can put a text into the clipboard of the owner. The owner then pastes it after the unlock.
- Each file from the phone gets the quarantine mark of macOS before it shows in Downloads. So macOS examines a program or an installer before it opens the first time. When the mark fails, the file does not arrive.

## Images from the phone

- The tile Paste to Mac sends the copied PNG, JPEG or HEIC when the clipboard has one. With none, it sends the copied text.
- The phone reads only the types of the clipboard before the tap. iOS can ask the person after the tap.
- PNG, JPEG and HEIC go with their own bytes. The Mac writes an upright PNG first and the original format second, as one item.
- An image has 16 MB and 50 million pixels at most. For a larger image, the phone gives the limit and offers Send as File.
- In View-Only, the Mac clipboard does not change, and the phone says why.
- While an image is on its way, a second tap sends nothing. With a newer copy, the phone says that a different transfer is active.

## Images from the Mac

- With Copy From Mac on, a copied PNG, JPEG or HEIC goes to the phone with its own bytes. A TIFF becomes a PNG.
- Text wins when a copy has text and a picture of this text. A copied web image has a link and a picture, and then the picture wins.
- A copy with a private mark never leaves the Mac, also not as text. The Mac looks for the mark before and after it reads the copy (`ClipboardTypes.privateMarks` in `apps/HostMac/Productivity/HostClipboardChoice.swift`).
- A copy that came from another device of the person does not go again.
- The Mac reads and converts one picture at a time, so quick copies of large pictures do not fill the memory. It drops an older copy before the read and before the conversion (`hostPicture` in `apps/HostMac/State/HostSessionController+ClipboardImages.swift`).
- An app can clear the clipboard first and write its copy later. The Mac looks again until the clipboard has something.
- A newer copy on the Mac or from the phone stops the image that is on its way. The phone writes only the newest copy of the present sync.
- When a person copies something on the phone during the transfer, this copy stays, and the image goes away.
- A text over 32 KB, an image over the limit and a block of macOS give a message on the phone. A text over 32 KB that a person copied on the phone gives a message too, and it does not go to the Mac. The message for a block of macOS shows one time in a Session.
- When macOS blocks the clipboard, the Mac does not look at the copy. So this message can also come after a private copy, and it says only that macOS blocks the clipboard.
- Privacy Lock drops the image. No image waits for the unlock.

## Checks before the image parser

- Each side reads the first bytes before it gives the data to the image parser of Apple (`ClipboardImageType.init(startOf:)`). Only the start of a PNG, a JPEG or a HEIC passes, and on the Mac also a TIFF.
- The type, the width, the height, the size and the checksum must agree with the offer.
- The Mac keeps an image from the phone only in memory. It takes only the bytes that the offer names.
- A file transfer never reaches the clipboard, also not with the number of an image.

## Limits

- The Mac cannot send a file to the phone. So a copied image over 16 MB stays on the Mac, and the message says so.
- An app that sets no private mark on a password still shares it. Copy From Mac is off until a person turns it on.
- iOS stops Vetro some seconds after the person opens a different app. The item on its way and each later one then fail. The sheet says to keep Vetro open.
- The test of the full path sends 512 MB, because a slow test Mac needs too much time for 2 GB. A run with 2 GB passed on 25 December 2026 in 45 seconds.
- 2 GB are approximately 5 minutes of video with 4K and 60 pictures for each second.
- The round trip does not show a low bandwidth. So the first transfer on such a connection shows its real time 2 seconds after the start.
- 128 KB on the way limit the speed. With a round trip of 50 ms, 2.6 MB per second are possible at most, so 2 GB need 14 minutes.
- A Live Photo that failed after its photo goes again as a photo and a video. The Mac then has the photo two times.
- Nobody tested a Live Photo, a video that is only in iCloud and a cancel during a download on a real iPhone yet.
- A Live Photo has the two file names that iOS puts into it. A cancelled Live Photo can leave its photo on the Mac.
- iOS can ask before Vetro reads the clipboard. This question does not lock Vetro (ADR 0034). Nobody tested this on a real iPhone yet.
- Nobody pasted an image into real Mac apps yet. The walk below needs a person.

## Acceptance criteria

- Given 3 selected photos, then the Mac has 3 files with the names and the checksums of the present versions [criterion:PHOTO-1].
- Given a Live Photo, then the Mac has 1 photo and 1 video [criterion:PHOTO-2].
- Given an item that is only in iCloud, then the phone shows the download, and Cancel stops it [criterion:PHOTO-3].
- Given another Session, View-Only or Cancel, then 0 more items go. Try Again sends nothing to another Mac [criterion:PHOTO-4].
- Given failed items, then Try Again sends only these items. Review of a request keeps them [criterion:PHOTO-5].
- Given a file of 2 GB, then it arrives. Given a larger file or an older Mac with a file over 100 MB, then 0 bytes go and a text gives the limit [criterion:LARGE-1].
- Given a file of any size, then the memory of each app grows by less than 100 MB [criterion:LARGE-2].
- Given too little space on the Mac, then 0 bytes go, and the phone names the missing size and offers Free Up Space. The button shows only while the full Mac is connected [criterion:LARGE-3].
- Given a transfer of a minute or more, then the phone says the time before the first byte. After it, the phone says the remaining time [criterion:LARGE-4].
- Given Cancel, a lost Session or a crash of the Mac app, then 0 parts of the file stay on the Mac [criterion:LARGE-5].
- Given a locked Mac, then it takes 0 files and keeps its clipboard, and the phone says why [criterion:LOCKED-MAC-1].
- Given a file from the phone, then it has the quarantine mark of macOS [criterion:RECEIVED-1].
- Given a copied image on the phone, then the Mac clipboard has it after 1 tap [criterion:IMAGE-1].
- Given a copied image on the Mac with sync on, then the phone clipboard has it with the same bytes [criterion:IMAGE-2].
- Given a private copy, then 0 bytes leave the Mac [criterion:IMAGE-3].
- Given an image or a text over its limit, then a message says so. The phone can send its image as a file [criterion:IMAGE-4].
- Given wrong bytes, a wrong size, View-Only or App Lock, then no clipboard changes [criterion:IMAGE-5].
- Given a newer copy during a conversion, then the Mac converts 1 picture at a time and reads 0 older copies. It converts 0 copies that got old during their read [criterion:IMAGE-6].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| PHOTO-1 | `client-photos-order` | `apps/ClientAppleTests/ClientPhotoTests.swift` |
| PHOTO-2 | `client-photos-live` | `apps/ClientAppleTests/ClientPhotoTests.swift` |
| PHOTO-3 | `client-photos-icloud`, `client-photos-cancel`, `client-photos-verifying` | `apps/ClientAppleTests/ClientPhotoTests.swift` |
| PHOTO-3 | `client-file-early-cancel`, `client-file-cancel-window` | `apps/ClientAppleTests/ClientProductivityHardeningTests.swift` |
| PHOTO-4 | `client-photos-session`, `client-photos-refused`, `client-photos-lock`, `client-photos-lock-sheet`, `client-photos-lost` | `apps/ClientAppleTests/ClientPhotoTests.swift` |
| PHOTO-5 | `client-photos-try-again`, `client-photos-quick-try` | `apps/ClientAppleTests/ClientPhotoRetryTests.swift` |
| PHOTO-5 | `client-photos-review` | `apps/ClientAppleTests/PhotoPagesTests.swift` |
| LARGE-1 | `large-file-wire`, `large-file-bit` | `Tests/CoreProtocolTests/LargeFileProtocolTests.swift` |
| LARGE-1 | `client-file-limit`, `client-file-exact-limit` | `apps/ClientAppleTests/ClientLargeFileTests.swift` |
| LARGE-2 | `large-file-window` | `Tests/CoreProtocolTests/LargeFileProtocolTests.swift` |
| LARGE-2 | `client-large-file-memory` | `apps/ClientAppleTests/ClientLargeFileTests.swift` |
| LARGE-2 | `large-file-memory`, `host-file-parts-memory` | `apps/HostMacTests/HostLargeFileTests.swift` |
| PHOTO-4 | `client-photos-one-mac` | `apps/ClientAppleTests/MacSwitchTests+Files.swift` |
| LARGE-3 | `host-file-space`, `host-file-space-answer`, `host-file-space-disk` | `apps/HostMacTests/HostLargeFileTests.swift` |
| LARGE-3 | `client-space-one-mac` | `apps/ClientAppleTests/MacSwitchTests+Files.swift` |
| LARGE-3 | `client-file-space` | `apps/ClientAppleTests/ClientLargeFileTests.swift` |
| LARGE-3 | `client-photos-space`, `client-photos-space-lock`, `client-photos-space-end` | `apps/ClientAppleTests/ClientPhotoRetryTests.swift` |
| LARGE-4 | `client-file-expected-time`, `client-file-speed`, `client-file-known-speed`, `client-file-stall`, `client-file-late-answer`, `client-file-message` | `apps/ClientAppleTests/ClientLargeFileTests.swift` |
| LARGE-4 | `client-photos-time`, `client-round-trip` | `apps/ClientAppleTests/ClientPhotoRetryTests.swift` |
| LARGE-5 | `client-large-file-cancel`, `client-file-measure-cancel`, `client-file-lost` | `apps/ClientAppleTests/ClientLargeFileTests.swift` |
| LARGE-5 | `large-file-cancel`, `host-file-leftover`, `host-file-leftover-start`, `host-file-leftover-disk` | `apps/HostMacTests/HostLargeFileTests.swift` |
| LOCKED-MAC-1 | `locked-mac-files`, `locked-mac-stops-file`, `locked-mac-reason`, `locked-mac-clipboard` | `apps/HostMacTests/HostLockedMacFileTests.swift` |
| RECEIVED-1 | `host-file-quarantine`, `host-file-mark-first` | `apps/HostMacTests/HostLockedMacFileTests.swift` |
| IMAGE-1 | `client-image-push`, `client-image-second-tap` | `apps/ClientAppleTests/ClientClipboardImageTests.swift` |
| IMAGE-1 | `host-clipboard-image-push` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-2 | `clipboard-choice`, `clipboard-picture`, `host-clipboard-image-copy`, `host-clipboard-image-newest`, `host-clipboard-image-push-wins`, `host-clipboard-image-stop` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-2 | `client-image-receive` | `apps/ClientAppleTests/ClientClipboardImageTests.swift` |
| IMAGE-3 | `clipboard-private`, `clipboard-private-real`, `host-clipboard-private`, `host-clipboard-late-mark` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-4 | `host-clipboard-notice` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-4 | `client-image-large`, `client-clipboard-notice`, `client-text-too-long` | `apps/ClientAppleTests/ClientClipboardImageTests.swift` |
| IMAGE-5 | `clipboard-image-wire`, `clipboard-image-limits`, `clipboard-image-direction`, `clipboard-image-start` | `Tests/CoreProtocolTests/ClipboardImageProtocolTests.swift` |
| IMAGE-5 | `host-clipboard-image-refused`, `clipboard-staging`, `clipboard-own-receiver` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-5 | `client-image-refused`, `client-image-late`, `client-image-alone` | `apps/ClientAppleTests/ClientClipboardImageTests.swift` |
| IMAGE-6 | `host-clipboard-image-one-at-a-time`, `host-clipboard-image-old-read` | `apps/HostMacTests/HostClipboardImageTests.swift` |

## Walk on real devices

| Step | Action | Expected |
|---|---|---|
| 1 | On an iPhone, tap Send Photos and select 3 photos. | Downloads on the Mac has 3 files with their names. |
| 2 | Send 1 Live Photo. | Downloads has 1 photo and 1 video. |
| 3 | Send 1 video that is only in iCloud. Tap Cancel during the download, then send it again. | The first try stops. The second try shows the download and then the transfer. |
| 4 | Copy a photo in Photos on the iPhone. Tap Paste to Mac. Paste it into Notes, Preview and a browser on the Mac. | Each app shows the photo one time. |
| 5 | Turn on Copy From Mac. Copy an image in a browser on the Mac. Paste it into Messages on the iPhone. | The image shows. |
| 6 | Copy a password in a password manager on the Mac. | The phone clipboard does not change. |

## Formal model

`formal/SharedMediaSafety.tla` has one phone, one photo, two Sessions and two copies on the Mac.
It has these rules:

- A photo goes only to the Mac of its own Session.
- A private copy never leaves the Mac.
- An old copy never replaces a newer one on the phone.
- Nothing reaches the phone clipboard during App Lock, and nothing reaches the Mac in View-Only.
