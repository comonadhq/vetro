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
- When the Mac already checks a photo, Cancel waits for the answer, so the sheet never says Cancelled for a saved photo.
- Vetro loads, sends and deletes one item at a time, and it reads the file in small parts.
- Each item belongs to the Session of the tap. When the Session ends or changes, the item goes to no other Mac.
- The sheet shows each item with its state. View-Only, a lost Session and Cancel end all items. A refused item ends only itself.
- App Lock hides the sheet, and the items go on while iOS runs Vetro, because the person approved them before the lock. The sheet shows again after the unlock.
- When the Mac gives no answer for the photo of a Live Photo, the video does not go, and the sheet shows a failure.
- When the person closed the sheet and an item failed, the sheet opens again at the end. This is also true when the Session ends.
- When the Session ends while the Mac checks a photo, the sheet says that the Mac possibly has it.
- A file, the photos and a clipboard image never go at the same time.
- One file can have 100 MB at most, as each file transfer.

## Images from the phone

- Send Clipboard sends the copied PNG, JPEG or HEIC when the clipboard has one, and the copied text when it has none.
- The phone reads only the types of the clipboard before the tap. iOS can ask the person after the tap.
- PNG, JPEG and HEIC go with their own bytes. The Mac writes an upright PNG first and the original format second, as one item.
- An image has 16 MB and 50 million pixels at most. For a larger image, the phone gives the limit and offers Send as File.
- In View-Only, the Mac clipboard does not change, and the phone says why.
- While an image is on its way, a second tap sends nothing. With a newer copy, the phone says that a different transfer is active.

## Images from the Mac

- With Clipboard Sync on, a copied PNG, JPEG or HEIC goes to the phone with its own bytes. A TIFF becomes a PNG.
- Text wins when a copy has text and a picture of this text. A copied web image has a link and a picture, and then the picture wins.
- A copy with a private mark never leaves the Mac, also not as text. The Mac looks for the mark before and after it reads the copy (`ClipboardTypes.privateMarks` in `apps/HostMac/Productivity/HostClipboardChoice.swift`).
- A copy that came from another device of the person does not go again.
- An app can clear the clipboard first and write its copy later. The Mac looks again until the clipboard has something.
- A newer copy on the Mac or from the phone stops the image that is on its way. The phone writes only the newest copy of the present sync.
- When a person copies something on the phone during the transfer, this copy stays, and the image goes away.
- A text over 32 KB, an image over the limit and a block of macOS give a message on the phone. The message for a block of macOS shows one time in a Session.
- When macOS blocks the clipboard, the Mac does not look at the copy. So this message can also come after a private copy, and it says only that macOS blocks the clipboard.
- Privacy Lock drops the image. No image waits for the unlock.

## Checks before the image parser

- Each side reads the first bytes before it gives the data to the image parser of Apple (`ClipboardImageType.init(startOf:)`). Only the start of a PNG, a JPEG or a HEIC passes, and on the Mac also a TIFF.
- The type, the width, the height, the size and the checksum must agree with the offer.
- The Mac keeps an image from the phone only in memory. It takes only the bytes that the offer names.
- A file transfer never reaches the clipboard, also not with the number of an image.

## Limits

- The Mac cannot send a file to the phone. So a copied image over 16 MB stays on the Mac, and the message says so.
- An app that sets no private mark on a password still shares it. Clipboard Sync is off until a person turns it on.
- iOS stops Vetro some seconds after the person opens a different app. The item on its way and each later one then fail. The sheet says to keep Vetro open.
- The limit of 100 MB is approximately 14 seconds of video with 4K and 60 pictures for each second. The owner decides about a higher limit.
- Nobody tested a Live Photo, a video that is only in iCloud and a cancel during a download on a real iPhone yet.
- A Live Photo has the two file names that iOS puts into it. A cancelled Live Photo can leave its photo on the Mac.
- iOS can ask before Vetro reads the clipboard. With App Lock on, this question can lock Vetro, and the image then does not go. Nobody tested this on a real iPhone yet.
- Nobody pasted an image into real Mac apps yet. The walk below needs a person.

## Acceptance criteria

- Given 3 selected photos, then the Mac has 3 files with the names and the checksums of the present versions [criterion:PHOTO-1].
- Given a Live Photo, then the Mac has 1 photo and 1 video [criterion:PHOTO-2].
- Given an item that is only in iCloud, then the phone shows the download, and Cancel stops it [criterion:PHOTO-3].
- Given another Session, View-Only or Cancel, then 0 more items go [criterion:PHOTO-4].
- Given a copied image on the phone, then the Mac clipboard has it after 1 tap [criterion:IMAGE-1].
- Given a copied image on the Mac with sync on, then the phone clipboard has it with the same bytes [criterion:IMAGE-2].
- Given a private copy, then 0 bytes leave the Mac [criterion:IMAGE-3].
- Given an image or a text over its limit, then a message says so. The phone can send its image as a file [criterion:IMAGE-4].
- Given wrong bytes, a wrong size, View-Only or App Lock, then no clipboard changes [criterion:IMAGE-5].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| PHOTO-1 | `client-photos-order` | `apps/ClientAppleTests/ClientPhotoTests.swift` |
| PHOTO-2 | `client-photos-live` | `apps/ClientAppleTests/ClientPhotoTests.swift` |
| PHOTO-3 | `client-photos-icloud`, `client-photos-cancel`, `client-photos-verifying` | `apps/ClientAppleTests/ClientPhotoTests.swift` |
| PHOTO-3 | `client-file-early-cancel`, `client-file-cancel-window` | `apps/ClientAppleTests/ClientProductivityHardeningTests.swift` |
| PHOTO-4 | `client-photos-session`, `client-photos-refused`, `client-photos-lock`, `client-photos-lock-sheet`, `client-photos-lost` | `apps/ClientAppleTests/ClientPhotoTests.swift` |
| IMAGE-1 | `client-image-push`, `client-image-second-tap` | `apps/ClientAppleTests/ClientClipboardImageTests.swift` |
| IMAGE-1 | `host-clipboard-image-push` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-2 | `clipboard-choice`, `clipboard-picture`, `host-clipboard-image-copy`, `host-clipboard-image-newest`, `host-clipboard-image-push-wins`, `host-clipboard-image-stop` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-2 | `client-image-receive` | `apps/ClientAppleTests/ClientClipboardImageTests.swift` |
| IMAGE-3 | `clipboard-private`, `clipboard-private-real`, `host-clipboard-private`, `host-clipboard-late-mark` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-4 | `host-clipboard-notice` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-4 | `client-image-large`, `client-clipboard-notice` | `apps/ClientAppleTests/ClientClipboardImageTests.swift` |
| IMAGE-5 | `clipboard-image-wire`, `clipboard-image-limits`, `clipboard-image-direction`, `clipboard-image-start` | `Tests/CoreProtocolTests/ClipboardImageProtocolTests.swift` |
| IMAGE-5 | `host-clipboard-image-refused`, `clipboard-staging`, `clipboard-own-receiver` | `apps/HostMacTests/HostClipboardImageTests.swift` |
| IMAGE-5 | `client-image-refused`, `client-image-late`, `client-image-alone` | `apps/ClientAppleTests/ClientClipboardImageTests.swift` |

## Walk on real devices

| Step | Action | Expected |
|---|---|---|
| 1 | On an iPhone, tap Send Photos and select 3 photos. | Downloads on the Mac has 3 files with their names. |
| 2 | Send 1 Live Photo. | Downloads has 1 photo and 1 video. |
| 3 | Send 1 video that is only in iCloud. Tap Cancel during the download, then send it again. | The first try stops. The second try shows the download and then the transfer. |
| 4 | Copy a photo in Photos on the iPhone. Tap Send Clipboard. Paste it into Notes, Preview and a browser on the Mac. | Each app shows the photo one time. |
| 5 | Turn on Clipboard Sync. Copy an image in a browser on the Mac. Paste it into Messages on the iPhone. | The image shows. |
| 6 | Copy a password in a password manager on the Mac. | The phone clipboard does not change. |

## Formal model

`formal/SharedMediaSafety.tla` has one phone, one photo, two Sessions and two copies on the Mac.
It has these rules:

- A photo goes only to the Mac of its own Session.
- A private copy never leaves the Mac.
- An old copy never replaces a newer one on the phone.
- Nothing reaches the phone clipboard during App Lock, and nothing reaches the Mac in View-Only.
