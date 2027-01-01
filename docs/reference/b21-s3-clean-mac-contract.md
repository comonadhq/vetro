# B21/S3 Free Up Space Contract

This document gives the rules of Free Up Space: a person gets disk space back on the Mac from the phone (`#244`).
`docs/reference/b14-s2-care-contract.md` holds the rules for the preview, View-Only and the audit log.
`docs/adr/0011-protocol-versions-for-v1-features.md` holds the message numbers.

## Groups

| Group | At the start | End | Places on the Mac |
|---|---|---|---|
| Caches and Logs | on | deleted | Each folder of `~/Library/Caches` that has the ID of an app, and each entry of `~/Library/Logs` |
| Build Data | on | deleted | Each project of Xcode, and the Go build cache |
| Package Caches | on | deleted | The download caches of 11 developer tools |
| Xcode Device Files | off | deleted | Each device version that Xcode copied |
| Simulators | off | deleted | Each simulator that is shut down |
| Trash | off | deleted | `~/.Trash` |
| Old Installers | off | Trash | Disk images and packages in Downloads with no change in 30 days |
| App Leftovers | off | Trash | Settings and files with the ID of an app that is not on the Mac, with no change in 90 days |
| Other Caches | off | Trash | Each other entry of `~/Library/Caches` |
| Large Files | off | Trash | Files of 250 MB or more in the home folder that are in no other group |

- Only a known kind of item goes with no tap. This is a cache with the ID of an app, a log, or a folder of `CleanupTool`.
- Some tools keep the only copy of a file of a person in Caches, for example a film that waits for its upload. A list of bad names never knows the next tool.
- An ID has three parts or more, it starts with an internet domain, and its second part has a letter. So `electron-v1.2.3` is no ID. A file in Caches is never a known cache (`CleanupPolicy.isKnownCache` in `apps/HostMac/Care/CleanupPolicy.swift`).
- Other Caches is off. A person selects each folder, and no circle selects all of them. Its text says that some tools keep their only copy there.
- `CleanupPlaces` is the one list of the places (`apps/HostMac/Care/CleanupPlaces.swift`). `CleanupPolicy` compares each item with it at the scan and again before the removal.
- A file is in one group only, so each sum counts it one time. A disk image or a package that Old Installers lists is not in Large Files. A younger one is in Large Files.
- A group that is on has no place in Documents, Desktop, Downloads, Pictures, Mail, iCloud or an app container.
- A person can lose own work in Xcode archives, local Maven packages, virtual machines, photo libraries and other document packages. So these are never in a group.
- The caches of JetBrains and Android Studio also hold the history of local changes, so they stay.
- The store of pnpm, the shared cache of Yarn, and the caches of uv, Poetry, Playwright and Cypress stay, because programs run from them.
- The caches of antidote and antibody stay, because each new shell runs scripts from them.
- The cache of rclone holds files that wait for their upload, and the cache of Deno holds local databases. So both always stay.
- All packages of R share the folder `org.R-project.R`, and some keep saved results there. So it always stays, in Caches and as an app leftover.
- The path comes from the source of R. Nobody looked at it on a Mac with R yet.
- A folder in Caches or Logs that holds a program stays, with a reason of its own. Some tools keep a complete Java there, and a removal breaks each program that needs it.
- A program is a file with a run permission and the first bytes of a Mac program. In a folder that ends in `.app`, `.bundle`, `.framework` or `.jdk`, each file with a run permission counts. The Mac reads only the first 4 bytes of such a file (`apps/HostMac/Care/CareFiles+Programs.swift`).
- This rule is not for Package Caches and Build Data, because their tools make the programs again. The rules for running programs and tools protect them.
- The Go build cache also holds the inputs that a fuzz test found. A new fuzz test finds them again.
- A folder of Apple or of Vetro stays. A cache of an open app stays. Its folder can have the ID, the maker, the product or the full name of the app.
- An item stays while a program runs from it. The Mac compares the path of each running program with the item. `CleanupActivity` does this in each group, at the scan and directly before the removal (`apps/HostMac/Care/CleanupActivity.swift`).
- When the Mac cannot list its programs, each item stays.
- The item that holds the running Vetro for Mac stays, with a reason of its own.
- A cache, build or package folder that changed in the last 10 minutes stays, because a tool can use it. The Mac reads the full folder for this rule, at the scan and again before the removal.
- A tool that only reads a cache changes no date. So the caches and the build data of a tool stay while the tool runs, at the scan and again before the removal.
- App Leftovers needs an ID with 3 parts or more, and no change at any depth in 90 days. When another app of the same maker is on the Mac, the item does not show.

### Tools that keep a cache

| Family | Programs | Folders that stay |
|---|---|---|
| Swift | `swift` and its parts, `clang`, `ld`, `xcodebuild`, `xctest` | Each project of Xcode, Swift Package Manager |
| Rust | `cargo`, `rustc`, `rustdoc`, `clippy-driver`, `rust-analyzer` | Cargo |
| Go | `go`, `gopls` | The modules and the build cache of Go |
| Java | `java`, `gradle` | Gradle, Coursier |
| JavaScript | `node`, `npm`, `pnpm`, `yarn`, `bun` | npm, pnpm, Yarn, Bun |
| Python | `python`, `pip` | pip |
| Ruby | `ruby`, `brew`, `pod` | Homebrew, CocoaPods |

- `CleanupToolFamily` is the one list (`apps/HostMac/Care/CleanupToolFamily.swift`). It compares the file name of the program, with no version number.
- A Gradle daemon or a language server can run for days as `java` or `node`. So a program keeps only the folders of its own family, and a person can still remove the others.
- The Mac does not read the arguments of a program. So each `java`, `node`, `python` or `ruby` program counts, also when it does not use the cache.
- An open Xcode with no build keeps nothing. A build of Xcode starts `clang` or `swift-frontend`.

## Scan

- `CleanupScanner` reads one group after the other and sends each finished group (`apps/HostMac/Care/CleanupScanner.swift`). One group has 20 seconds and a scan has 60 seconds.
- Stop ends the scan. The finished groups stay valid, so a person can clean before the scan ends. The phone names each group that has no complete answer.
- One message holds one group, with at most 500 items and 60 KiB. The rest is a count and a size, and the Mac never removes it.
- The size is the space that leaves the disk. A file with two names counts one time, and only when both names are in the item. A copy that shares its blocks with another file counts 0.
- A file that is only in the cloud, a file in iCloud and an item on another disk stay out. The scan downloads nothing.
- The Mac reads the device number of the home folder one time for each scan, and again before each removal. An item with a different number is on another disk, also when that disk is at a place of a group.
- A move out of a synced folder deletes the file on each device of the person. So an item in such a folder does not move to the Trash.
- `CleanupSyncedFolders` finds these folders (`apps/HostMac/Care/CleanupSyncedFolders.swift`). It knows the marker files of the usual sync tools, for example `.stfolder`, in each folder above the item up to the home folder. It also knows the usual names of client folders in the home folder.
- A synced folder with no marker and another name does not look different from an ordinary folder. So the Mac can still list its large files, and the person selects each one.
- `CareFiles` opens a folder one time and reads each child relative to that open folder (`apps/HostMac/Care/CareFiles+Size.swift`). A link adds no bytes.

## Full Disk Access

- macOS has no function that tells an app if it has Full Disk Access. The database that other apps read does not open from macOS 27 on.
- `SystemCleanupPort` opens the Trash first. Only when that works, it opens one more protected folder. So a Mac with no access gets one attempt and no question on its screen.
- With no access, five groups work. The phone says so below the number, names the other five and tells how to give access. Other Caches needs the access too, because the Mac examines the Trash before each move.
- Permissions in Vetro for Mac names the number of these groups. The number comes from `CleanupAccess`, as in the scan, so a new group changes both (`apps/HostMac/UI/Settings/PermissionsPane.swift`).

## Removal

- `CleanupRemover` reads the attributes, the identity and the policy of each item again (`apps/HostMac/Care/CleanupRemover.swift`).
- An item that apps do not make again must be the same as at the scan. When its size or its change date is different, it stays. For a folder, the Mac reads all its content again, so a change deep in the folder counts too. A folder that was too large for a full read at the scan is compared only at its top.
- `CareFiles+RemoveTree` moves the item into a private folder beside it, examines it there and then removes it in steps of 64 files. A link goes, and its target stays.
- Each step needs View-Only off, the Accessibility permission, the same Session and no Stop. Else the rest gets its old name back.
- A locked file stays with its folder, and the result names it.
- A path has a maximum length, so a very deep folder gets a short name in the private folder. When it cannot go, it goes back to its old place first. When this place is gone, it gets a visible name beside the item, and the audit log names it.
- After a crash, the rest stays in the private folder. The next scan offers it as an item, because a scan never moves a file.
- A stop in the middle of a package cache can leave one incomplete package. The command of the tool, for example `go clean -modcache`, repairs it.
- Apple keeps a list of the simulators, and a removed folder leaves a dead entry in it. So the signed program `simctl` of Apple removes a simulator. Vetro examines the signature before each start, and it reads the state of the simulator directly before the removal.
- Files that move to the Trash free no space. The page says so before the start, and the result says it again.
- An item that is already gone before its removal does not stay on the Mac, so the result does not count it. The audit log names it.
- An item moves to the Trash with the function of macOS, directly from its old place. So macOS knows this place.
- `CareFiles+SystemTrash` examines the folder, the item and the Trash directly before this move (`apps/HostMac/Care/CareFiles+SystemTrash.swift`). After the move, it compares the device and the file number. A different item goes back to its place, and the result names the failure.

## A locked Mac

- A scan and a clean start only on an open Mac. A stranger can hold a phone with an open Session, and a scan shows names of personal files.
- The Mac examines the lock when the work starts, so a scan that waited does not start on a locked Mac (`apps/HostMac/State/HostSessionController+Cleanup.swift`). The list stays valid, so a person can clean after the unlock with the same list.
- A scan or a list of apps that runs when the Mac locks itself ends with a refusal. The same holds after a stop of the sharing. No more names go out. The groups that the phone already has stay on it.
- The phone names the lock and the step to unlock. This holds for the button, for Clean in the widget and for an open page.
- A locked Mac also gives no list of its open apps and quits none. A list that is on its way when the Mac locks does not go out (`apps/HostMac/State/HostSessionController+OpenApps.swift`).
- In that state, Open Apps names the lock, and the phone asks for no list until the unlock.
- The numbers of the complete Mac and its status for the widget go out also with a locked screen. They name no app and no window.
- A clean that already runs goes on when the Mac locks itself, because a person confirmed its list and nobody can change it.
- A Delete during a scan starts its clean after the scan. When the Mac is locked at that moment, nothing goes, and the page says so.

## Age of a list

- `CarePreviewLedger` keeps only the newest list, for 10 minutes, on a clock that a person cannot change (`apps/HostMac/Care/CarePolicy.swift`). A preview of Remove App has its own place and does not end this list.
- A later choice gets the answer for an old list, removes nothing and writes one audit entry.

## Audit log

- A scan writes the folders that it reads. A clean writes one start and one end for each group, with the paths, the count and the bytes.
- For an item in the Trash, the end entry has the old path and the name in the Trash.
- When the log takes no start entry, the Mac does not touch that group.
- A request to quit an app writes one start and one end. With no start entry, the app gets no request.

## Phone

- `CleanupModel` holds the groups and the choice (`apps/ClientApple/State/CleanupModel.swift`). `FreeUpSpaceSheetView` shows one large number, one button and the groups (`apps/ClientApple/UI/Care/FreeUpSpaceSheetView.swift`).
- The bar at the lower edge has the color of the page and a soft fade (`KitBottomEdge`). No letter of the list shows behind it.
- The number has only bytes that leave the disk. A line above the button names the bytes that go to the Trash.
- A size of 10 GB or more has one decimal at most. Each sum adds the sizes that the page shows, so it agrees with its parts. The number that grows while the Mac cleans follows the same rule.
- A cache has the name of its tool, for example npm or Go, with the path below it. `CleanupTool` is the one list for the Mac and the phone (`Sources/CoreProtocol/CleanupTool.swift`).
- While the Mac removes files, the page shows the name of the present group below the number. The Mac sends this group with the progress.
- The free space before and after is the footer of the list of the result. When both texts are equal, the footer gives the free space and the size of the disk.
- Each group has one sentence that says what goes or what the person loses (`CleanupCopy.loss(of:)`).
- Delete is the only red text and the only question. It names the size, the Mac and each group.
- Large Files and Other Caches show no circle until the person selects an item. A tap on that circle only clears the choice, so one tap cannot select all personal files.
- In Caches and Logs, Build Data and Package Caches, a new scan keeps the choice for each path. It does so also after a clean and after the sheet closed. This is safe, because apps make this content again and it holds no work of a person.
- In each other group, a choice belongs to one exact item. The Mac sends a fingerprint of the size, the change date and the file number (`apps/HostMac/Care/CleanupFingerprint.swift`). So a new item with an old path is off until the person taps it.
- Close drops a scan, keeps a list for 10 minutes and lets a clean go on. View-Only and the end of the Session forget everything.
- After Close, a Delete during a scan goes on. The next open shows the result of a clean that ended behind a closed sheet.
- App Lock forgets a list. A clean goes on only when its message already went to the Mac.
- App Lock drops each other Delete, and the phone sends nothing. After the unlock, the page says that nothing went and asks for a new scan.
- A Stop always goes to the Mac, also when App Lock starts at that moment, because a Stop only keeps files.
- After 70 seconds with no message, the phone says that the Mac gave no answer.
- A Mac with an older Vetro gets no message. The phone says so and opens the update page.

## Open apps

- Mac Resources lists the open apps by memory. The memory has the helpers of the app: its child processes and the programs in its bundle (`apps/HostMac/Productivity/HostOpenApps.swift`).
- Quit is the normal quit of macOS. The app can ask a question on the Mac. After 8 seconds the phone says that the app is still open.
- Only an app of the sent list, with the same start time, gets the request. The Finder and Vetro have no Quit.
- A closed app keeps its row, so the next app does not move under the finger.
- Mac Resources always has the part Open Apps. In View-Only, it shows the reason and the next step.
- With an older Vetro on the Mac, it shows the same update row as Free Up Space. When the Mac refuses the list, a message ends the wait.

## Messages

- `CleanupMessage` and `OpenAppsMessage` hold the kinds (`Sources/CoreProtocol/CleanupGroups.swift`, `Sources/CoreProtocol/OpenApps.swift`). Both need bit 16.
- `docs/reference/first-message-contract.md` has the limits for answers that wait.
- An older phone that asks for the old list gets a refusal, and its Session goes on.

## Acceptance criteria

- Given a folder that becomes a link during the walk, then the size adds no byte of the target [criterion:CLEAN-SIZE-1].
- Given a list that is 10 minutes old, when the phone sends a choice, then the Mac refuses and removes nothing. A preview in Remove App does not end a younger list [criterion:CLEAN-AGE-1].
- Given a new scan, then only caches and logs, build data and package caches are on [criterion:CLEAN-DEFAULT-1].
- Given a Mac with each kind of junk, then the scan lists ten groups with sizes and no protected file [criterion:CLEAN-GROUPS-1].
- Given a group that is on, then it has no place in a private folder [criterion:CLEAN-PRIVATE-1].
- Given a folder in Caches with no ID of an app, then it needs its own tap and goes to the Trash [criterion:CLEAN-KNOWN-1].
- Given a choice, then the Mac removes only those items of the newest list and reports the space [criterion:CLEAN-ONLY-1].
- Given a personal item that is new or changed, then an earlier tap does not select it and does not remove it [criterion:CLEAN-EXACT-1].
- Given installers, leftovers or large files, then the Mac moves them to the Trash, and the log has both names [criterion:CLEAN-TRASH-1].
- Given a file in a folder that a sync tool watches, then it does not move to the Trash [criterion:CLEAN-SYNC-1].
- Given a place that is on another disk, then no item of it shows and none goes [criterion:CLEAN-DISK-1].
- Given no Full Disk Access, then five groups work, the list names the rest, and the scan opens no protected folder. Permissions on the Mac gives the same number [criterion:CLEAN-ACCESS-1].
- Given View-Only, a lost permission, Stop or an open app, then nothing more goes [criterion:CLEAN-RIGHTS-1].
- Given a program that runs from an item, then the item stays in each group, at the scan and at the removal [criterion:CLEAN-PROGRAM-1].
- Given a build tool that runs, then its caches and its build data stay, at the scan and at the removal [criterion:CLEAN-TOOL-1].
- Given a folder in Caches or Logs that holds a program, then it stays, and the phone shows the reason [criterion:CLEAN-HOLDS-1].
- Given a link, a replaced folder, a locked file or a stop, then only the item goes, and the rest stays [criterion:CLEAN-TREE-1].
- Given a simulator, then only a closed one goes, through the signed program of Apple [criterion:CLEAN-SIM-1].
- Given a scan or a clean, then the log has the device, the paths, the result and no file content [criterion:CLEAN-LOG-1].
- Given the phone, then its choice, its texts and its rules for Close, App Lock and time are as above [criterion:CLEAN-PHONE-1].
- Given App Lock before the clean message went, then nothing goes, and the page says so after the unlock [criterion:CLEAN-PHONE-2].
- Given a locked Mac, then no scan and no clean starts, and a clean that runs goes on [criterion:CLEAN-LOCKED-1].
- Given the open apps, then the list has their memory, and Quit asks exactly one app [criterion:OPEN-APPS-1].
- Given no list of the open apps, then Mac Resources says why and names the next step [criterion:OPEN-APPS-2].
- Given a locked Mac, then no name of an open app goes out, and no app quits [criterion:OPEN-APPS-3].
- Given the messages, then each one keeps its bytes, its limits, its direction and bit 16 [criterion:CLEAN-WIRE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| CLEAN-SIZE-1 | `care-size-descriptor` | `apps/HostMacTests/CareDirectorySizeTests.swift` |
| CLEAN-AGE-1 | `care-preview-age` | `apps/HostMacTests/HostUninstallPreviewAgeTests.swift` |
| CLEAN-AGE-1 | `care-preview-pages` | `apps/HostMacTests/CarePolicyTests.swift` |
| CLEAN-DEFAULT-1 | `cleanup-default-groups` | `Tests/CoreProtocolTests/CleanupProtocolTests.swift` |
| CLEAN-DEFAULT-1 | `client-clean-first-choice` | `apps/ClientAppleTests/CleanupModelTests.swift` |
| CLEAN-KNOWN-1 | `clean-known-cache` | `apps/HostMacTests/CleanupPolicyTests.swift` |
| CLEAN-KNOWN-1 | `client-clean-own-tap` | `apps/ClientAppleTests/CleanupModelTests.swift` |
| CLEAN-GROUPS-1 | `clean-groups-scan`, `clean-list-limit`, `clean-one-group` | `apps/HostMacTests/CleanupScannerTests.swift` |
| CLEAN-PRIVATE-1 | `clean-private-safe` | `apps/HostMacTests/CleanupScannerTests.swift` |
| CLEAN-PRIVATE-1 | `care-policy-allowlist` | `apps/HostMacTests/CleanupPolicyTests.swift` |
| CLEAN-ONLY-1 | `clean-only-chosen`, `clean-newest-scan`, `clean-gone`, `clean-cancel` | `apps/HostMacTests/HostCleanMacTests.swift` |
| CLEAN-EXACT-1 | `clean-fingerprint` | `apps/HostMacTests/CleanupScannerTests.swift` |
| CLEAN-EXACT-1 | `clean-changed-item`, `clean-changed-deep` | `apps/HostMacTests/CleanupInUseTests.swift` |
| CLEAN-EXACT-1 | `client-clean-exact-item` | `apps/ClientAppleTests/CleanupModelTests.swift` |
| CLEAN-TRASH-1 | `clean-to-trash` | `apps/HostMacTests/HostCleanMacTests.swift` |
| CLEAN-TRASH-1 | `clean-put-back`, `clean-trash-wrong-item` | `apps/HostMacTests/CleanupTrashTests.swift` |
| CLEAN-SYNC-1 | `clean-synced-folder` | `apps/HostMacTests/CleanupSyncedFolderTests.swift` |
| CLEAN-DISK-1 | `clean-other-disk` | `apps/HostMacTests/CleanupOtherDiskTests.swift` |
| CLEAN-ACCESS-1 | `clean-no-access` | `apps/HostMacTests/CleanupScannerTests.swift` |
| CLEAN-ACCESS-1 | `permissions-skipped-groups` | `apps/HostMacTests/HostPermissionsPaneTests.swift` |
| CLEAN-RIGHTS-1 | `clean-view-only`, `clean-lost-control`, `clean-stop` | `apps/HostMacTests/HostCleanMacTests.swift` |
| CLEAN-RIGHTS-1 | `clean-stop-scan`, `clean-in-use` | `apps/HostMacTests/CleanupScannerTests.swift` |
| CLEAN-PROGRAM-1 | `clean-running-program`, `clean-program-after-scan`, `clean-own-app`, `clean-open-app-name` | `apps/HostMacTests/CleanupInUseTests.swift` |
| CLEAN-TOOL-1 | `clean-build-tool` | `apps/HostMacTests/CleanupBuildToolTests.swift` |
| CLEAN-HOLDS-1 | `clean-holds-programs` | `apps/HostMacTests/CleanupProgramsTests.swift` |
| CLEAN-TREE-1 | `clean-tree-link`, `clean-tree-swap`, `clean-tree-interrupt`, `clean-tree-locked`, `clean-tree-deep-stop`, `clean-tree-deep-locked` | `apps/HostMacTests/CareTreeRemovalTests.swift` |
| CLEAN-SIM-1 | `clean-simulators` | `apps/HostMacTests/HostCleanMacTests.swift` |
| CLEAN-SIM-1 | `clean-simulator-program` | `apps/HostMacTests/SimulatorControlTests.swift` |
| CLEAN-LOG-1 | `clean-audit`, `clean-audit-first` | `apps/HostMacTests/HostCleanMacTests.swift` |
| CLEAN-PHONE-1 | `client-clean-choice`, `client-clean-texts`, `client-clean-loss`, `client-clean-result`, `client-clean-sizes`, `client-clean-tool-names`, `client-clean-present-group` | `apps/ClientAppleTests/CleanupModelTests.swift` |
| CLEAN-PHONE-1 | `client-clean-flow`, `client-clean-early`, `client-clean-close`, `client-clean-lock`, `client-clean-time`, `client-clean-older-mac` | `apps/ClientAppleTests/ClientCleanupTests.swift` |
| CLEAN-PHONE-1 | `cleanup-bar-edge` | `apps/ClientAppleUITests/SearchFieldEdgeUITests.swift` |
| CLEAN-PHONE-1 | `client-voiceover-audit` | `apps/ClientAppleUITests/VoiceOverUITests.swift` |
| CLEAN-PHONE-2 | `client-clean-lock-early`, `client-clean-lock-stop` | `apps/ClientAppleTests/ClientCleanupTests.swift` |
| CLEAN-LOCKED-1 | `clean-locked-start`, `clean-locked-running` | `apps/HostMacTests/HostCleanLockedMacTests.swift` |
| CLEAN-LOCKED-1 | `client-clean-mac-locked` | `apps/ClientAppleTests/ClientCleanupTests.swift` |
| CLEAN-LOCKED-1 | `answers-scan-locked` | `apps/HostMacTests/HostWaitingAnswersTests.swift` |
| OPEN-APPS-1 | `open-apps-memory`, `open-apps-quit`, `open-apps-listed`, `open-apps-view-only` | `apps/HostMacTests/HostOpenAppsTests.swift` |
| OPEN-APPS-1 | `client-open-apps-rows`, `client-open-apps-quit` | `apps/ClientAppleTests/ClientOpenAppsTests.swift` |
| OPEN-APPS-2 | `client-open-apps-reason`, `client-open-apps-refused` | `apps/ClientAppleTests/ClientOpenAppsTests.swift` |
| OPEN-APPS-3 | `open-apps-locked`, `open-apps-locked-late` | `apps/HostMacTests/HostOpenAppsTests.swift` |
| OPEN-APPS-3 | `client-open-apps-locked` | `apps/ClientAppleTests/ClientOpenAppsTests.swift` |
| CLEAN-WIRE-1 | `cleanup-wire`, `cleanup-wire-limits`, `cleanup-direction` | `Tests/CoreProtocolTests/CleanupProtocolTests.swift` |

## Walk on a real Mac

| Step | Action | Expected |
|---|---|---|
| 1 | Write down the free space of the Mac. Open Free Up Space on the phone with no Full Disk Access. | Five groups have sizes. The list names the other five. No question shows on the Mac. |
| 2 | Tap the main button and then Delete. | The Mac removes the three groups. The free space on the Mac grows by about the shown size. |
| 3 | Give Full Disk Access to Vetro for Mac and scan again. | All groups work. When macOS closes the app, it opens again without help. |
| 4 | Select one large file, two old installers and one folder of Other Caches. | All four are in the Trash on the Mac. Write down if Put Back in the Finder returns each one to its folder. |
| 5 | Open Mac Resources and quit an app with unsaved text. | The Mac asks to save, and the phone says that the app is still open. |

## Formal model

`formal/CleanMacSafety.tla` has one Mac, two scans, three items and one phone.
At each time, one app, build tool or program can use one item.
One personal item can change one time, or a new item can take its place after a clean.
A person can tap Delete during a scan, and a group can still arrive after that.
Control can come back while the Mac still ends a clean.
One item is a cache that Vetro knows. The other two are a file of a person and a cache that Vetro does not know.
It has these rules:

- Only the items that the person confirmed go. A group that arrives after Delete does not go.
- Nothing goes with no control, after Stop or from an old list.
- After a loss of control, nothing more of that clean goes, also when control comes back.
- An open app keeps its files.
- Only a known kind of item is on with no tap. A loss of control ends each earlier tap.
- No item goes while a program runs from it, also when the program started after the scan.
- No cache goes while its build tool runs.
- No personal item goes that is different from the item of the scan.
- A tap for an old item never selects a new one.
