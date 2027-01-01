# The walk on real devices before version 1.0

This page is the one list of everything that a person must look at on real devices before version 1.0. No test and no simulator can prove these rows.
The GitHub issues in the last column close into this page. So each row here is the only place that holds its step.

## The rules

- Write one record with the date, the versions, the name of each row and its result.
- A failed row gets its own new issue, with the name of the row in the title. The earlier issue stays closed.
- When the column Stops the release says yes, a failed row holds the release. It does this until a build has the repair and the row passes.
- When the column says no, do the row while Apple reviews the app. A failed row gets its issue, and the owner decides if the repair goes into this release or into the next one.
- "Write down" asks for a number or a fact that nobody has yet. It never fails a row.
- When a later build changes the function of a row, do the row again.
- Use the release build of both apps, not a debug build. Only X1 and M1 to M6 need a build of your own.

## What you need

| Thing | For |
|---|---|
| A Mac with macOS 27.3 that never had Vetro. macOS possibly keeps its permissions for the full Mac, so a new user account is not sufficient | Visit 1 |
| A MacBook that you use each day, with a release candidate of Vetro, a second display, two Spaces and a backup | All visits |
| An iPhone with Face ID and mobile data. Delete Vetro from it first | All visits |
| A second iPhone with a camera for 240 pictures per second. Before visit 1, pair it with the release candidate of the MacBook. It is also the hotspot for another Wi-Fi | Visits 1, 2, 3 and 8 |
| An iPad, first with no keyboard. Then a keyboard, a mouse with side buttons and an Apple Pencil | Visits 1, 10 and 11 |
| A Mac with no display, for example a Mac mini | Row N6 |
| A test account on the Mac. Its password has the letters y and z, a number and a sign, because a German layout has them at other places | Visit 9 |
| A router that you can turn off, AirPods, headphones and loudspeakers | Visits 2 and 7 |
| Xcode 27.3 or later, and the source code of Vetro | Rows L20, R5, T1 and X1 |
| Three Mac games of different types, and a game controller | Visit 3 |
| A password manager, a small app that you dragged into Applications, and an app from the App Store | Visit 5 |
| A live session of Claude Code, and one Apple Account on the Mac and the iPhone | Visit 9 |
| Vetro for Mac 1.0.0-rc.16 or later, Codex and OpenCode 2, each signed in, and a document for Preview. The menus of Preview are in English | Row R10 |
| A Tailscale account with administrator rights, and a Cloudflare tunnel | Visit 8 |
| A TestFlight build and two sandbox accounts for purchases | Visit 12 |
| A second person who counts, three people who speak, and a person who does not know Vetro | Visits 1, 7 and 13 |

## The time

Nobody did this walk yet, so each time is an estimate. One person needs approximately 25 hours for all rows, which is three to four days.
The 43 rows that stop the release need approximately 5 hours and 15 minutes. A failure there loses data, shows an old picture of the Mac or gives access with no permission. Or it stops a person who installs, pairs, pays or connects. The two films and the functions that are off need 4 more hours.

| Visit | Place | Rows | Time | Rows that stop the release | Time |
|---|---|---|---|---|---|
| 1. A new phone and a new Mac | Home Wi-Fi | 22 | 3 h | 10 | 1 h |
| 2. A Session at home | Home Wi-Fi | 20 | 2 h 30 min | 6 | 25 min |
| 3. Hands and keys | Home Wi-Fi | 20 | 3 h | 5 | 30 min |
| 4. Windows and displays | At the Mac with two displays | 7 | 1 h 45 min | 1 | 40 min |
| 5. Files and care | Home Wi-Fi | 8 | 1 h 15 min | 3 | 30 min |
| 6. Widgets, Siri and the end of a Session | Home Wi-Fi | 13 | 1 h 30 min | 2 | 10 min |
| 7. Voice | A normal room | 18 | 3 h | 5 | 25 min |
| 8. Away from home | Mobile data and another Wi-Fi | 9 | 1 h 15 min | 1 | 15 min |
| 9. Alerts, approvals, agents and Ask | Home, with Wi-Fi and mobile data | 17 | 2 h 45 min, and 70 min of wait for R5 | 9 | 1 h |
| 10. An iPad and its accessories | Home Wi-Fi | 8 | 1 h 30 min | 0 | 0 |
| 11. Accessibility and languages | Home Wi-Fi | 4 | 1 h | 0 | 0 |
| 12. The plan | Home Wi-Fi | 2 | 1 h 15 min | 1 | 20 min |
| 13. People who do not know Vetro | A normal room | 2 | 1 h | 0 | 0 |

## The shortest path

Do these rows before you send the app to Apple, in this order. Each of them stops the release.

1. Visit 1: F1, A1, A2, A3, B1, B2, B4, J7, J9, A5.
2. Visit 2: G1, G2, K6, C1, C2, C3.
3. Visit 3: L1, L3, L5, L13, L14.
4. Visit 4: G5.
5. Visit 5: P5, P6, P8.
6. Visit 6: Q4, Q7.
7. Visit 7: D1, D4, D5, D8, Y2.
8. Visit 8: B6.
9. Visit 9: H2, C4, C5, R1, E2, E3, R2, R3, R4.
10. Visit 12: V2.

## Visit 1. A new phone and a new Mac

Use the new Mac and the iPhone with no Vetro. A second person counts each tap, each question of the system and each text that the first person must read.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| F1 | Turn on Airplane Mode, open a new Vetro and tap Try a Sample Mac. | The sample works. | yes | none |
| F2 | Dictate into it. | iOS asks for the microphone, and the words go into the page. | no | none |
| J1 | End the sample and turn off Airplane Mode. Tap Send to Mac, send the address with AirDrop and open it on the Mac. Do B1 and B2 with a new install of Vetro, because this step can already bring the question for the local network. | The Mac downloads Vetro for Mac, and step 1 on the iPhone has a check mark. | no | #241 |
| A1 | Open the disk image and start Vetro from it. | macOS shows no warning. Vetro offers to move itself into Applications and starts again from there. | yes | #16 |
| A2 | Click the button for the screen and allow it in System Settings. | The setup continues by itself. When macOS wants a restart of the app, Vetro says so. | yes | #241, #258 |
| J2 | When macOS asks for the restart, choose Later. Remove the permission, do A2 again and choose Quit & Reopen. | Each time, the setup comes back in front, looks at the screen and goes to the next step. Write down each question of macOS. | no | none |
| A3 | Click the button for the control. Follow the lines of the setup in System Settings. | The page System & App Protection Override opens, and the names in the setup are the names in macOS. After Override System Protections, the setup continues in 2 seconds with no other click. | yes | #241, #258 |
| A4 | Click Refuse in the question for the local network. | The code still shows, and one line says how to repair it. | no | none |
| B1 | End the sample and turn off Airplane Mode. On the Mac, click Show the Code and allow the local network. Open Vetro on the iPhone and tap Scan the Code. | iOS asks for the camera and for the local network. No question comes before a tap. | yes | #241 |
| B2 | Scan the code. | The Mac is paired in 10 seconds. iOS asks 2 questions and no more. With an open plan, 3 taps or fewer lead to the live picture, with the 2 answers in this number. Write down the taps and the questions. | yes | #241 |
| B4 | Buy the yearly plan in the sandbox. | The page shows both prices, the 3 free days and the date of the first charge. The Mac opens directly after the payment. | yes | #17, #241, #267 |
| B3 | Refuse the camera, and use the link of the Mac. | The page accepts the link that the Mac copied. | no | none |
| J3 | Follow the practice card to its end, and type into the text field that the Mac shows. End the Session and open a second one. | Each of the five actions gets its check mark, and the word arrives in the field. The card does not come back. | no | #241 |
| J4 | Open Pair Device on the Mac during a Session of the iPhone, and click End Session. Scan the new code with the Camera app of the iPad, and then in the scanner that opens. | The sheet names the iPhone and shows no code before End Session. The first Session of the iPad shows the full picture with Touch. The iPhone says that another device controls the Mac. | no | #241, #265 |
| J5 | Remove Vetro for Mac from the list of A3. Add it again with Choose Apps for one app. Type into a different app from the phone. Then follow the step that Vetro names. | The Mac says that it can control only some apps, and the phone says why the keys do nothing. After the step, keys work in each app. Write down what a tap on the Dock, Spotlight and Control Center does before the step. | no | #258 |
| J6 | Close the setup with no click on Done, and restart the Mac. | Write down what the phone and the first line of the Mac app say. With no Done, Vetro does not open at login (ADR 0035). | no | #261 |
| J7 | Click Done in the setup. Restart the Mac, sign in and do not touch it. Open the Mac on the phone. | The phone connects in 60 seconds. | yes | #261 |
| J8 | Run `kill -9` on `VetroHost` in Terminal and connect. Do the same with `VetroKeeper`. | Vetro for Mac opens by itself, and the phone connects again in 30 seconds. macOS starts `VetroKeeper` again. | no | #261 |
| J9 | Click Stop Sharing, restart the Mac and sign in. | The phone cannot connect, and the first line of the Mac app gives Start Sharing. | yes | #261 |
| J10 | Do steps 6, 7 and 13 of the walk in `docs/reference/mac-self-start-contract.md`. They are Quit, Login Items and Stay Awake for Your Phone. | Each step gives the result of that page. | no | none |
| A5 | On the MacBook, update the release candidate with its own update. The MacBook has macOS 27.3, the earlier permission for control and a paired iPhone. | The new app has the name Vetro for Mac, keeps each Pairing and opens at login. macOS asks for no new permission, and the control from the phone still works. | yes | #16, #106, #258 |
| A6 | Update a release candidate with the package manager. | The old app is gone and the new one runs. | no | #16 |

## Visit 2. A Session at home

Use the home Wi-Fi. For K1, prepare a video with 60 pictures per second that is longer than 6 minutes.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| K1 | Play the video on the Mac. Turn on Record Timing in Settings, Diagnostics, and tap Reset Timing while the video plays. Move, click, drag and type for 5 minutes, and never stop the video. Tap Export Timing. | Picture Interval (95%) is 17.5 ms or less. The motion is smooth, with no stop, no step back, no black area and no broken blocks. Write down the interval and Pictures with No Time. When many pictures have no time, the interval proves nothing, so do the row again. | no | #10, #268, #272 |
| K2 | Film 20 clicks with the second phone at 240 pictures per second. The film shows the finger, the iPhone and the Mac. | In 19 of 20 clicks, the change shows on the iPhone in less than 25 ms. At this speed, 25 ms is 6 pictures of the film. Write down each number. Record Timing cannot prove this number. | no | #10 |
| K3 | Open the same Mac from the iPad during the Session. | The iPad says that another device controls this Mac. The Session of the iPhone continues. | no | #10 |
| K4 | Stop the video and leave the Mac still. Change one letter in a text on the Mac. | The changed letter shows at once. | no | #268 |
| G1 | Open a Session and go to the Home Screen for 20 seconds. Open a window on the Mac in that time, and then leave the Mac still. Return. | The last picture or a page that loads shows first. The live picture with the new window follows and does not wait for a change on the Mac. No End page comes. | yes | #268, #272 |
| G2 | Turn off the Wi-Fi of the iPhone for 10 seconds. | The Session continues by itself, and the picture never goes black. | yes | none |
| K5 | Lock a drag on a file and keep Vetro open. Turn off the Wi-Fi of the Mac or the router for 10 seconds. Use no setting of the iPhone, because Vetro then drops the file for a different reason. | The Mac lets the file go after approximately 2 seconds. The phone shows no locked drag when the connection is back. | no | #254 |
| K6 | Play a fast animation on the Mac. Hold back the network of the Mac or of the router for 1 second, and then let all pictures go at once. Stop the animation in that second on a picture that looks different from the one before. Leave the Mac still for 5 seconds and compare both screens. Do it 3 times. Use no setting of the iPhone. | Each time, the same Session goes on, and the phone shows the last picture of the Mac and keeps it. | yes | #70 |
| K7 | Set Auto-Lock to 30 seconds, open a Session and touch nothing for 1 minute. End the Session and wait again. | The screen stays on during the Session. After the end, the iPhone locks itself. | no | #282 |
| G3 | Leave Vetro for an hour and return. | One line says that the picture is old, until the live one comes. | no | none |
| G4 | Open Control Center and take a phone call while the Mac plays sound. | The sound returns after each of them. | no | #268 |
| K10 | When the picture stops or turns black in a visit, wait 5 seconds and change nothing. Then open Diagnostics. | The picture comes back by itself. Write down what the phone did before. With no such fault, write "not seen". | no | #268 |
| C1 | Choose Private and leave Vetro during a Session. Return. | The picture is blurred, Face ID starts by itself and the picture is sharp again. | yes | #268 |
| C2 | Cover the camera and choose Use Passcode. | The passcode of the iPhone opens Vetro on Private. On Strict it does not. | yes | none |
| C3 | Open a Session with a page of text on the Mac. Look at the app switcher on each level. | No level shows a word of the Mac. Relaxed and Private show only blurred colors, and Strict shows a plain page. | yes | #268 |
| G8 | Turn on Private, open Details of a Mac and lock the iPhone. Unlock it. | The same page is open again after Face ID. | no | none |
| K8 | In a Session, open This Mac and choose the other Mac below Switch Mac. Type a word there and change back. | Each change needs no first page. The picture, the view and the keys belong to the shown Mac. The other Mac shows no Session and no held key. | no | #159 |
| G9 | Change to a second Mac while the network is off. Turn the network on. | Vetro waits and then connects. | no | none |
| K9 | Close the lid of the Mac during a Session. Open it and connect again, and then quit Vetro on the Mac. | The iPhone says that the Mac went to sleep, and the second time that Vetro closed. | no | none |
| H1 | Open Settings on the iPhone during a Session, and turn Ask off on the Mac. Look at Ask Vetro too. | The row of Ask says where to turn it on, with no new Session and no Face ID. | no | #266 |

## Visit 3. Hands and keys

Use the iPhone and the Mac at home. For L5, save your work on the Mac first.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| L1 | In Touch, use Finder and Notes: tap a file, move a window by its title, hold an item and lift, scroll a list with one finger and then with two. Change to Pointer and use the trackpad. | Each tap hits the thing under the finger, and the window follows the finger. The lift opens the Mac menu, and the list scrolls. The trackpad moves the pointer from its last place. | yes | #53 |
| L2 | Turn on View-Only at the Mac. Tap, drag, scroll and pinch on the phone. | Nothing happens on the Mac, and the phone says that View-Only is on. | no | #53, #54, #56 |
| L3 | Scroll with two fingers in Finder, Mail, Notes and Safari: one fast flick, then a slow move with a rest before the lift. In Mail, flick the sidebar and scroll the messages directly after it. | Each list follows the fingers with no jump. The flick runs on and stops softly, and after the slow move the page stands still at once. The second list moves at once. | yes | #54, #293 |
| L4 | Scroll in Maps and in Freeform. Scroll sideways in Safari on a page that has an earlier page. | Maps moves and does not zoom, and Freeform moves its board. Write down if Safari still goes back a page. Put both results into ADR 0028. | no | #293 |
| L5 | Set the input source of the Mac to French. On the drawn Mac keys, type A, Z, 1 and the full stop. Then use Command-A and Undo in the Shortcut Bar. In Split View, pinch out and in on the trackpad with Safari in front, and then on the picture. Do all of it again with German, and one time with your own layout. | Each key types the sign that it shows. Command-A selects the text and quits no app. Undo takes back the last change and closes no window. On the trackpad, a pinch out makes the page larger and a pinch in makes it smaller. On the picture, a pinch changes only the picture on the phone. | yes | #56, #252 |
| L6 | Open the keyboard of iOS. Type "naïve café" with an emoji, one Japanese or Korean sentence, and one sentence with the microphone of that keyboard. Do it in Notes and in the address bar of Safari. | The Mac has exactly the same text, each word one time. | no | #160 |
| L7 | With Automatic Keyboard on, fill 3 fields in each of Safari, Mail and System Settings. Film one field. Close the keyboard by hand one time. | The last used keyboard opens approximately 0.5 seconds after a field gets the focus, and it goes away after the field. After the close by hand, it stays closed until the next field. | no | #253 |
| L8 | In Key Feedback, choose Mechanical. Play music on the Mac with the Mac sound on, and type 20 letters. Turn on the silent switch and type again. | Each key clicks at once, and the music does not stop. With the silent switch on, no key makes a sound. The light tap of the phone stays, and this is correct. | no | #166 |
| L9 | Add two own shortcuts to the Shortcut Bar for one Mac app: a normal one, and Control with the right arrow. Connect again and tap both. The Mac needs two Spaces. | Both keys are there, and each one does its action one time. | no | #252 |
| L10 | Turn on Left-Handed Controls, and change Tracking Speed during a stroke. In Finder, hold a file until the drag locks, lift, slide to a second window and tap. | The speed changes at once. The file moves to the second window with one tap, and no drag locks by accident. Write down the speed that suits the hand. | no | #254 |
| L11 | Hold the iPhone on its side. Show and hide the keyboard 20 times with both thumbs at rest. Then work for 5 minutes, also with still thumbs. Upright, pull the V button up 5 times and the white arrow down 5 times. | The rest works 19 of 20 times or more, and each pull works. Write down the number of wrong openings. With more than one in 5 minutes, the distance or the time of the rest changes. | no | #289 |
| L12 | Put the cursor at the end of a text and hold Fn on the keyboard of the Mac. Type Space, e and f from the phone. Do it again with the right arrow held. | The three keys arrive as text. No emoji panel, no full screen and no other Globe shortcut opens. | no | #288 |
| L13 | Click the password field of a sign-in page in a browser on the Mac. Type some letters from the phone, use one saved entry of a password manager, move the pointer, press Escape and click outside the field. | The password bar opens, and the letters and the saved entry arrive in the field. The pointer and the click work. The person leaves the field with no step at the Mac. | yes | #257 |
| L14 | Do one harmless step of Ask and one menu command from Commands. Then turn on Secure Keyboard Entry in Terminal, bring a different app to the front and do both again. Turn Secure Keyboard Entry off and wait. | Before, both work. While macOS keeps the field open, the Mac does neither. After it ends, the Mac does nothing until the person asks again. Write down what the phone says. | yes | #257 |
| L15 | In Settings, When Vetro Opens, choose the last Mac, then the list, then one Mac with Touch and the full picture. Close Vetro fully and open it after each choice. | Each start does what the sentence on the page says. | no | #265 |
| L16 | Swipe with three fingers up, down, left and right, and with four fingers up and down. Then open the fn layer and use the keys for brightness, play and sound. | Mission Control, App Exposé, the Spaces, Apps and the desktop open. Each key does its action one time. | no | none |
| L17 | Play one Mac game that locks the pointer with the gamepad on the screen: walk, turn, aim and fire at the same time. Play two games of other types. Pair a controller with the phone and play the first game again. | Each input arrives and the camera turns. With the controller, the controls on the screen hide, and its inputs reach the game. Write down the names of the games. | no | #247 |
| L18 | Hold the left stick and lock the phone. | The figure in the game stops in 2 seconds, and no key stays down. | no | #247 |
| L19 | Film 20 presses in the gamepad as in K2. | The goal is 20 ms or less in 19 of 20 presses. Write down the numbers. | no | #247 |
| L20 | In the settings of Device Hub, turn on the setting for two fingers, because Vetro cannot see it. Open a map in a simulated iPhone. Turn on Simulator Fingers in This Mac, and pinch, turn and slide with two fingers. Lock the iPhone in the middle of a pinch. | The map zooms, turns and moves, and two gray dots show. Each gesture starts at the center of the simulated screen. After the lock, no touch and no Option key stays down. When nothing works, the new issue repairs the mode or hides its tile. | no | #163 |

## Visit 4. Windows and displays

Use the Mac with the second display. Only N6 needs the Mac with no display.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| G5 | Turn on Fit to iPhone in Windows. Do steps 3, 7 to 12, 14 to 16 and 19 to 21 of the walk in `docs/reference/b20-s2-device-display-contract.md`, with this switch in place of the pill. | Each shape comes in 2 seconds with its windows. The windows and the displays go back when the Session ends, also after a forced quit of Vetro for Mac. When step 3, 8 or 16 loses a window or leaves a display, the switch goes behind a key before the release. | yes | #14, #242 |
| N1 | Open 5 different apps. In Windows, tap One Window and then One Above the Other, and change each half. | One window fills the picture, and two windows share it with no gap. When an app is too large, the sheet names the app and no window moves. | no | #250 |
| N2 | Tap Bring Here for a window on the other display. Move a different arranged window by hand on the Mac. End the Session. | The far window comes to the front. After the end, each window is at its old place, and the window that the person moved stays. | no | #250 |
| N3 | Tap Bring Here for a window at the bottom of the display, and rotate the phone at once. Then arrange a window of the external display, lock the Mac, end the Session and unlock the Mac. | The title bar stays on the picture. The window goes back to its display after the unlock. | no | #250 |
| N4 | Turn on Stage Manager. Use Fit to iPhone and do N1 again. | Write down each window that does not move. | no | #242, #250 |
| N5 | Choose one window in Windows, and click and type in it. On the first screen of Vetro, open a covered window, a closed one, and one on a locked Mac. | Only the chosen window shows, and each click lands at the point under the finger. For the closed window, the phone shows the desktop and the reason. The window of the locked Mac opens after the unlock. | no | #14 |
| N6 | Sign in on a Mac mini and allow both permissions. Close all windows and disconnect its monitor. Connect from the iPhone, and tap Fit to iPhone in the message or in Windows. End the Session and connect again. | The phone shows the Mac desktop in the shape of the iPhone, and the next Session shows it with no tap. After the last Session, the Mac lists no Vetro display. Write down which displays macOS names with no monitor. | no | #14 |

## Visit 5. Files and care

Use a Mac that has a backup, because P5, P6 and P8 remove real files.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| P1 | In This Mac, tap Send Photos and select 3 photos and 1 Live Photo. Keep Vetro open. | Downloads on the Mac has the 3 photos with their names. The Live Photo is 1 photo and 1 video. | no | #162 |
| P2 | Send 1 video that is only in iCloud. Tap Cancel during the download, and send it again with Vetro open. | The first try stops and leaves no file on the Mac. The second try shows the download and then the transfer. | no | #162 |
| P3 | Copy a screenshot on the iPhone, tap Paste to Mac and paste it into Notes, Preview and a browser. Turn on Copy From Mac, copy an image in a browser on the Mac and paste it into Messages on the iPhone. | Each app shows the image one time, in both directions. | no | #255 |
| P4 | With Copy From Mac on, copy a password in Passwords of Apple and in one other password manager on the Mac. | The clipboard of the iPhone does not change. Write down the name of each manager. An app that puts no private mark on its copy is a limit and no fault. | no | #255 |
| P5 | Write down the free space of the Mac, which has no Full Disk Access for Vetro. Open Free Up Space, read the list and close it. Open it again, tap the main button and Delete. | Five groups have sizes, and the list names the other five. No question shows on the Mac. After the close, nothing is gone. After Delete, only the listed items are gone, and the free space grows by approximately the shown size. Each developer tool and app still works. | yes | #48, #244 |
| P6 | Put copies of a large file and of old installers on the Mac, with one more file that stays. Give Full Disk Access and scan again. Clear the selection. Select one large file, two old installers and one folder of Other Caches. | When macOS closes Vetro, it opens again by itself. All groups work. Exactly the four items are in the Trash and not deleted, and the file with no selection is at its place. Write down if Put Back returns each one. | yes | #244 |
| P7 | Open Mac Resources and start heavy work on the Mac. Then quit an app that has unsaved text from the phone. | The change shows in 4 seconds. The Mac asks to save, and the phone says that the app is still open. | no | #244 |
| P8 | Open the small app that you dragged into Applications one time, and quit it. In Remove App, select it and cancel. Select it again and confirm. Then select an app from the App Store. | The page shows the name, the path, the size and what stays. Cancel changes nothing. The confirmation moves only the app to the Trash, and its documents and settings stay. macOS can ask for App Management. The app from the App Store shows its reason, because Vetro cannot remove it. | yes | #49 |

## Visit 6. Widgets, Siri and the end of a Session

Add the Connect widget and the Computer Status widget in each size first. Do Q11 last, because it turns the Mac off.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| G10 | Add the Connect widget to the Home Screen and tap it. | The Mac opens. | no | #19 |
| Q1 | Turn App Lock on. From a locked iPhone, start the Mac with the widget, with the Lock Screen widget, with the control in Control Center and with Siri. Do each one again with App Lock off. | With App Lock on, Face ID runs before any picture of the Mac. With App Lock off, the Mac opens after the unlock of the iPhone. The control and the Lock Screen show no name of a Mac. | no | #19 |
| Q2 | Close Vetro. Tap Refresh in the small and the medium Computer Status widget. Lock the iPhone and look at the Lock Screen widget. | New numbers show in 10 seconds or less. No name of a Mac shows on the locked iPhone. | no | #243 |
| Q3 | Tap Clean in the medium widget. Then tap Refresh in StandBy on the locked iPhone. Look at the widget again after 30 minutes. | Free Up Space opens on that Mac, and nothing goes before Delete. In StandBy, iOS asks for Face ID or the passcode first. Old digits are thin and keep their time. | no | #243 |
| Q4 | On the Mac, set When a Session Ends to Lock the Mac. End the Session and do not touch the Mac. Do it again and connect after 30 seconds. | The first time, the Mac locks after approximately 60 seconds. The second time, it does not lock. | yes | #168 |
| Q5 | Do Q4 again and move the trackpad after 45 seconds. Then lock the Mac from the phone, end the Session and unlock the Mac after 15 seconds. | The Mac does not lock while a person uses it. | no | #168 |
| Q6 | Set Sleep the Mac and end the Session. Wake the Mac after it sleeps. | The Mac sleeps after approximately 60 seconds and asks for the password after the wake. | no | #168 |
| Q7 | Set Lock the Mac. End the Session, close the lid after 10 seconds and open it after 1 minute. | The Mac asks for the password. | yes | #168 |
| Q8 | Set Do Nothing and close Vetro. Say "Lock", the name of the Mac and "in Vetro" to Siri. Use Sleep in the medium Connect widget and the Sleep control in Control Center. | Siri says the result, and the Mac locks. After each sleep, the Mac asks for the password. The widget and the control open Vetro, and Vetro shows a failure there. | no | #168, #169 |
| Q9 | Give the Mac a new address in the same Wi-Fi and tap Lock in the widget. | The Mac locks one time at its new address. | no | #169 |
| Q10 | Keep a Session open for longer than the display sleep time of the Mac. Then use Sleep in This Mac. | The display stays on during the Session. After Sleep, the Mac sleeps, and the phone does not wake it with a new connection. | no | none |
| Q11 | Turn the Mac off. Run the Siri Shortcut that opens it, tap Lock in the widget, and tap Refresh in Computer Status two times. | Siri and Lock each give one sentence with the reason. No Answer shows in 10 seconds or less, and the second tap works. | no | #19, #169, #243 |
| Q12 | Make a Device Group with one Mac, and run the Siri Shortcut that connects to it. Add a second Mac to the group and run it again. | With one Mac, its Session starts. With two, the list of the group opens and no Session starts. | no | #19 |

## Visit 7. Voice

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| D1 | On the iPhone, tap the microphone and speak into a text field of the Mac. | The words arrive. A stop loses no word. | yes | none |
| Y1 | In Settings, Keyboard & Trackpad, choose a second dictation language that is not on the iPhone. Dictate one sentence, tap the language key and dictate one sentence in the other language. | The phone asks before the download and shows the percent. Each sentence arrives one time in its own language. | no | #161 |
| D2 | Hold the microphone, speak and let go. | The words arrive when the finger lifts. | no | none |
| D3 | Do D1 with AirPods. Then take a phone call in the middle. | Dictation ends with one sentence that names the reason, and it keeps the words. | no | #268 |
| D4 | On the Mac, click Turn On and Talk, then Allow. | The Mac listens by itself. | yes | none |
| D5 | Say "Open Notes" and press Return. Then say "put it on the left" and click Undo. | Each step does what the card says. | yes | none |
| D6 | Say a sentence and click the microphone at once. | The sentence still arrives. | no | none |
| D7 | While the Mac listens, open Terminal and go back. | The card says that it is ready, with the button Talk. | no | none |
| D8 | Lock the Mac while it listens. | The orange dot of macOS goes away. | yes | none |
| D9 | Mute the microphone. | After 15 seconds the card names it. | no | none |
| D10 | Choose the locked iPhone as the microphone. Then unlock it. | The card says what to do. | no | none |
| D11 | Turn on Control-Shift-Space and use it in a code editor. | Ask opens, and the editor does nothing. | no | none |
| H3 | In Settings, Voice, choose to hold the key. Then hold the shortcut and speak. | Ask listens while the finger holds the key. | no | none |
| D12 | Do D5 with loudspeakers, with headphones and with VoiceOver. | Vetro does not hear its own voice. A person can approve a step with VoiceOver. | no | none |
| D13 | Three people say 20 requests each in a normal room. | Write the number of requests that Vetro understood. | no | none |
| Y2 | With Every step, say a request on the Mac and then say "Approve". After that, press the key for the approval. | The voice approves nothing, and the card asks for your hand. After the key, the step runs one time. | yes | none |
| Y3 | Play a video with speech for 5 minutes while the Mac listens. Say "stop" while Vetro speaks. Say 10 requests with Apple Speech and the same 10 with Whisper Base. | The video makes 0 cards. Vetro is silent in 1 second or less after "stop". Write down the number of correct cards for each engine. | no | none |
| Y4 | Use one built-in Skill in each of Notes, Mail, Preview, Finder and Safari, with data that you made for this try. | Write down each Skill that does not find its control. | no | none |

## Visit 8. Away from home

You can do this visit at home. For mobile data, turn off the Wi-Fi of the iPhone. The hotspot of the second phone is another Wi-Fi.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| B5 | Leave the Wi-Fi and open Vetro. | The first screen offers the way from outside one time and explains it. | no | none |
| B6 | Make sure that neither device has the Tailscale app. Sign in to Tailscale in Vetro on both devices. Turn off the Wi-Fi of the iPhone and open the Mac. | The Mac opens from the mobile network, with no wait of 5 seconds for the old address. The field for the name of the phone shows its model, for example iPhone 17 Pro, and the Mac shows `iphone-17-pro-vetro`. Write down the seconds of the connection. | yes | #24, #31, #39, #291 |
| S1 | In that Session, turn on Record Timing and play a video on the Mac for 2 minutes. Film 20 clicks as in K2. End the Session and run Connection Check. | The goal is 30 pictures per second, which is a Picture Interval of 33 ms, and 100 ms for a click. Connection Check shows no answer on the local network and a time for Tailscale. Write down the numbers and if the path is direct or a relay. | no | #24 |
| S5 | Use a Mac app that never ran and an iPhone with a plan and no Pairing. Start the clock at the first start of the Mac app. Sign in to Tailscale on the Mac, scan the code one time, sign in on the iPhone and turn off its Wi-Fi. | The live picture comes over mobile data in 120 seconds or less. | no | #31 |
| S6 | Pair two phones with different Tailscale accounts, and open the Mac from both over mobile data. Then permit only one account in the Mac settings. | Before, both phones connect. After it, only the phone of that account starts a Session. | no | #24 |
| S2 | Join another Wi-Fi and open the Mac over Tailscale. Count the seconds. Go back to the home Wi-Fi and open it again. | The Mac opens with no wait of 5 seconds for the old address. At home, the Session uses the Wi-Fi. | no | #291 |
| B7 | Try the personal hotspot, a network with only IPv6, a VPN, and the VPN of the Tailscale app. | The Mac opens, or one line names the cause. | no | #31 |
| S3 | Do runs 2, 3, 5 and 6 of `docs/reference/b10-s2-remote-setup-contract.md`. They are a lock of 60 seconds, a new name, an expired sign-in, a sign-out and device approval. | The iPhone shows Ready in 3 seconds after the lock. The new name shows. Renew Sign-In and the approval need no new Pairing, and the local network works all the time. | no | #31 |
| S4 | Pair at home, start a Cloudflare tunnel and open one Session at home. Then connect over mobile data. | The phone learned the new address, and the Mac opens with no new scan. | no | none |

## Visit 9. Alerts, approvals, agents and Ask

Use the test account on the Mac. Rows R3, E2, E3 and R4 need the Tailscale sign-in of B6.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| H2 | Find Unlock With iPhone on the Mac, turn it on and unlock the Mac from the phone. Do it again with the German layout on the Mac. | The switch is in Settings, Approvals. The Mac unlocks with each layout. | yes | #106 |
| C4 | Add a face to the iPhone. Then unlock the Mac from the phone. | The phone names the change. It asks for a confirmation on the Mac and not for a new Pairing. | yes | none |
| C5 | Confirm in the window on the Mac. | Unlock, password and approval work again. | yes | none |
| G6 | Ask the Mac for its password while a Session is open. | The panel of the phone says who must do the next step. | no | #106 |
| R1 | Turn on Fill Mac Password Prompts. Answer a password prompt of macOS from the phone, for example in Users & Groups. Then type into the locked window of a password manager. Do both with your own layout and with German. | Each character arrives one time and is correct, the prompt closes, and no key stays down. The phone never shows the saved password of the Mac. | yes | #106 |
| E1 | Turn on alerts on the phone only, close Vetro and send a test request. | The Mac says that no phone is connected. The page on the phone names the step on the Mac. | no | none |
| E2 | Turn on both switches and send it again. | The alert arrives with no name of the Mac. A tap opens the request. | yes | none |
| E3 | Answer the request of E2, end the Session and close Vetro. Send a new request and do nothing for 1 minute. | The Mac says "No phone connected in 1 minute." and names two things to check. Nothing is approved. | yes | none |
| R2 | Turn on both alert switches and close Vetro. Open an app on the Mac that asks macOS for a permission. Tap Allow in the alert and cancel Face ID. Do it again with a new question, and let Face ID pass. | Vetro connects and shows the text of the question. After the cancel, the app on the Mac has no permission. After Face ID, the Mac presses Allow one time. | yes | none |
| R3 | In Settings, Approvals, set up Commands of Claude Code and turn it on. Use mobile data and keep Vetro open. Cause two permission requests in a live session of Claude Code. Approve one and deny one. | The phone shows the folder and the full command. The approved command runs one time, and the denied one does not run. | yes | #246 |
| R4 | Turn on both alert switches and close Vetro. Cause one more request of Claude Code and tap the alert. Cause another one and do nothing for 1 minute. Then click Turn Off in Settings, Approvals. | One alert arrives with no name of the Mac. A tap opens the request with the full command. With no answer, the agent asks at the Mac. After Turn Off, the settings file is as before. | yes | #246 |
| R5 | Measure the delay of 50 alerts on Wi-Fi and of 50 on mobile data. `docs/reference/b21-s1-alert-delay.md` has the steps. Each run takes 35 minutes and needs no person. | 50 of 50 alerts arrive in each run, and 95 percent of them in 10 seconds or less. After a failure, the launch does not lead with alerts, and B21 D3 selects a push forwarder. | no | #246 |
| R6 | Start a real export with a progress bar on the Mac. In Windows, tap Tell Me When It Is Done, keep Vetro open and go to another room. Let one export end, and let one ask to replace a file. | The phone shows the progress and signals one time at the question and one time at the end. A tap on a button presses only that button on the Mac. | no | #245 |
| R7 | Turn Ask on at the Mac. In Commands, Ask Vetro, do 10 small tasks in 5 Mac apps, by text and by voice. Use a tab, a switch, a search text, a Delete button and a button in a web page. | 8 of 10 tasks or more end correctly, and 0 presses are wrong. Each time, the phone shows the app and a frame on the correct control. Do It does only that step. Delete and the web button wait for the finger. | no | #266 |
| R8 | Start a step and lock the Mac before Do It. Start another step and press Stop. | The task ends each time, and the Mac does nothing later. | no | #266 |
| R9 | Do the walk in `docs/reference/b23-s1-menu-search-contract.md`. It has 10 menu commands in 3 apps. | Each command runs one time. No search shows a title from the history of a browser. | no | none |
| R10 | Turn Ask on at the Mac. In Settings, Ask, Connect an Assistant, do the steps for Codex and then for OpenCode. Ask each one to look at a Preview window and zoom in. Turn on Allow proposals for actions before Connect. Then go to another app. | The command works as copied. The request waits for Connect, and the card names the assistant. Nothing goes out before you share it, and the picture grows only after your click. With the start line of the page, no assistant asks a question in Terminal after Connect. The other app ends the connection. | no | none |

## Visit 10. An iPad and its accessories

Use the iPad with no hardware keyboard for T2 to T6. Put the Mac on a US or British layout for T3. Then connect the mouse and the Pencil.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| T1 | In the source code on the Mac, run `VETRO_LIVE_POINTS=1 swift test --filter LivePointKindReport`. Terminal needs the Accessibility permission. Rest the pointer on a list, a title, a slider and a text in 10 common apps. | Most points give the correct kind in 50 ms or less. Write each app that gives `unknown` below Report of 10 apps in `docs/reference/touch-content-contract.md`. | no | #260 |
| T2 | In Touch, use the same 10 apps, with Finder and Notes: tap an item, scroll a page, move a window, hold a word in a text field and slide, and hold an item for its menu. | The tap hits the item. The page scrolls and selects nothing, the window moves, the text is selected, and the menu opens at the finger. | no | #53, #260 |
| T3 | In landscape in Split View, type a sentence on the key halves with one hand while the other hand moves the pointer. Move the divider. | No letter and no pointer movement is lost. The picture follows the divider, and the keys stay easy to hit. | no | #264 |
| T4 | Do L6 on the iPad. Then use the hide key and the floating keyboard. | The Mac has exactly the same text. The hide key closes the keyboard, and a floating keyboard stays open. | no | #160 |
| T5 | Show and hide the keyboard 20 times with both thumbs at rest, and hold the iPad for 5 minutes with still thumbs. | The rest works 19 of 20 times or more. Write down the number of wrong openings. | no | #289 |
| T6 | Use Fit to iPad in Windows in the full picture. Do steps 3, 9 and 17 of the walk in `docs/reference/b20-s2-device-display-contract.md`. | The view does not change, and the picture has no band. | no | #242 |
| T7 | Look in Settings, Accessibility, Touch, AssistiveTouch that iPadOS does not use the side buttons. Connect the mouse. Rest the pointer on a toolbar button of a Mac app, and press back and forward in a browser. Do the same with this mouse at the Mac. | The tooltip shows with no click, and only one arrow shows over the picture. The page goes back and forward as with the mouse at the Mac. Write down the browser and its result. | no | #164 |
| G7 | Turn on Draw With Pencil and rest the palm on the glass. Sign a PDF in Preview. Draw in an app that reads a tablet, press softly and firmly, and tilt the Pencil in four directions. Lock the iPad in the middle of a stroke. | The palm gives no click, no scroll and no pill. The line follows the tip and ends at the lock. In the drawing app, the width follows the pressure. Write down if the tilt to you and away from you has the correct direction. One width in Preview is correct. | no | #165 |

## Visit 11. Accessibility and languages

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| U1 | With VoiceOver on, open a Session with a real Mac on an iPhone. Go to the picture, the trackpad, Vetro Controls, the keys and the gesture guide. Click one button on the Mac and end the Session. | Each part speaks its name and what it does, and the click arrives on the Mac. | no | #61 |
| U2 | Set the iPhone to French. Open the first screen, a Session and the gesture guide. | All text is French, and no text is cut. | no | #61 |
| F3 | Use the sample Mac with VoiceOver, a hardware keyboard and an iPad. | Each control has a name, and each key arrives. | no | none |
| H4 | Open each page of Settings in both apps with VoiceOver. | Each control has a name and a correct place in the order. | no | none |

## Visit 12. The plan

Use a TestFlight build and the sandbox. Pull request #328 changes the payment page, so do this visit after its decision, and then look at B4 again.

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| V1 | Keep a Session open over one sandbox renewal. Cancel the plan and wait for its end. Close the payment page and quit Vetro before each next step: tap the Connect widget, ask Siri to connect, and ask Siri to lock the Mac. | The Session continues over the renewal. At the end it stops, the payment page opens and the Mac stays in the list. The widget and Siri Connect open Vetro with the payment page. For the lock, Siri names the plan. Nothing changes on the Mac. | no | #267 |
| V2 | With the second account, start the free days and then buy the one-time plan. Delete Vetro, install it again and tap Restore Purchases, on the iPhone and on the iPad. Then cut the internet, keep the Wi-Fi and open the Mac. | The page to cancel the subscription opens one time. The payment page is correct on both devices. The restore opens the plan, and the Mac opens with no internet. | yes | #17, #267 |

## Visit 13. People who do not know Vetro

| Step | Do | Correct result | Stops the release | Issues |
|---|---|---|---|---|
| W1 | A person who does not know Vetro reads 10 switches, 5 on the iPhone and 5 on the Mac, and 5 errors. The person says in own words what each one means. | 9 of 10 answers about the switches are correct, or more. Write down each sentence that misled the person. | no | #262 |
| W2 | Two more new people do A1 to B4 with no help. | Each one reaches the live picture, and each one names the two ways to reach the Mac. | no | none |

## Functions that are complete and off

Each build has these functions, and a key keeps them off. Nobody saw them on a real Mac yet.

| Function | Build | Key |
|---|---|---|
| X1. The pill Fit to iPhone | A development build of the iPhone app from Xcode | The launch arguments `-uk.co.comonad.vetro.client.fitOffer YES` and `-uk.co.comonad.vetro.client.fitOfferSessions 0` |
| X2. Only This Display | The release build of Vetro for Mac | `defaults write uk.co.comonad.vetro.host uk.co.comonad.vetro.host.onlyThisDisplay -bool YES` |
| X3. Black Screens | The release build of Vetro for Mac | `defaults write uk.co.comonad.vetro.host uk.co.comonad.vetro.host.blackScreens -bool YES` |

Use the Mac with the second display. Save your work first, because X2 and X3 change the screens of the Mac.

| Step | Do | Correct result | Issues |
|---|---|---|---|
| X1 | Do steps 1 to 6, 8 to 13 and 18 of the walk in `docs/reference/b20-s2-device-display-contract.md` with the pill. | Steps 1 to 3 and 8 to 13 pass. Write down the seconds from the tap to the sharp picture. | #242 |
| X2 | Run `scripts/probe-only-this-display.sh --change-displays` with one display and with two. Then turn the function on, connect a phone and move all windows. End Vetro with `kill -9`, with Quit, with a closed lid and with the end of the Session. | The report passes. The Mac screens return in 10 seconds or less each time. Put the last line of each run into `docs/reference/b20-s5-only-this-display-contract.md`. | #239, #242 |
| X3 | Do the 6 steps of the dark screen in `docs/reference/b22-s3-dark-screen-and-lid-probe.md`. Then turn the function on and turn on Black Screens in a Session. Play a video, press a key at the Mac, and end a second Session. | Each step passes. The Mac screens are black, and the picture on the phone stays smooth. The key brings the screens back, and the Session goes on. After the end, they are back in 2 seconds. | #167 |

What happens next:

| Result | X1 | X2 | X3 |
|---|---|---|---|
| A pass | A small change deletes the key, and each person gets the pill. | A small change deletes the key, and Windows shows the switch. | A small change deletes the key. The probe can also change up to four values in the code. |
| A failure | The pill stays off. The switch in Windows stays, when G5 passes. | The function goes away when the layout does not return after `kill -9`. | The function stays off and gets a new issue. |
| No look | The pill stays off in version 1.0. | The function stays off in version 1.0 and in `docs/roadmap.md`. | The function stays off in version 1.0 and in `docs/roadmap.md`. |

No result here stops the release, because no person gets these functions before the change.
The iPhone app of version 1.0 already has the switches of X2 and X3. Keep a key in Vetro for Mac until Apple approves an iPhone version whose notes name the function.

## Before the store

- Run `DesktopReturnTests` and `DesktopAskWindowFocusTests` while nobody uses the Mac. These four tests for the keyboard focus need an open screen.
- Film the video for App Review with a second camera and the final build. `docs/reference/app-review-notes.md` has the order and the place of the link (#17).
- Film the launch film on the same day. It has 60 to 90 seconds: scan the code, control the Mac from an iPhone and an iPad, and show the public code (#198).
- Run `scripts/make-release-media.sh` after the last change of the interface. Look at the 6 gallery pictures of 1270x760 and the thumbnail of 240x240. Copy them to a safe place, because a cleanup deletes `.build/release-media` (#198).
- Run `scripts/verify-client-release-archive.sh` on the release commit. Then App Store Connect must show 0 warnings about the privacy manifest.
- The owner chooses if a native reader looks at each of the 8 translations (#61).
- After the tag `v1.0.0`, run `brew install --cask comonadhq/tap/vetro-host` on a Mac with no Vetro. Vetro for Mac opens with no warning (#16).

## The iPhone as the microphone of the Mac

Version 1.0 does not contain this part. The owner can try it in a build of their own, with `VETRO_PARTS=VETRO_WORD_LINE`. It takes approximately 30 minutes, and no step stops the release.

| Step | Do | Correct result |
|---|---|---|
| M1 | Open Details of a Mac on the iPhone and tap Use as Microphone. Speak. | The words arrive in Ask on the Mac. The picture of the Mac stays closed. |
| M2 | Say a request that changes something. | Each step waits for a hand on the Mac, also with Destructive steps only. |
| M3 | Put the phone on the table for 10 minutes and speak from time to time. | The words still arrive. The iPhone stays cool. |
| M4 | Take a phone call, then connect headphones. | The phone says what happened and gives one button. |
| M5 | Leave the Wi-Fi and use Tailscale on mobile data. | The words still arrive. |
| M6 | Do M1 with VoiceOver. | The phone does not hear its own voice. |
