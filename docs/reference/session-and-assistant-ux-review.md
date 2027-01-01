# Vetro interface review, 28 December 2026

This review describes the build of 28 December 2026. Some names changed after it. `ask-contract.md` and `b20-s14-mac-homes-contract.md` hold the present names and places.

## What to ship first

A person who opens Vetro needs to know which Mac and display they control, what a request will change and how to stop it. Keep those answers visible during a session. The first successful use of Ask should be to find a control in a familiar app. A person can then try an action with a separate approval.

This review covers the local development build. The phone and tablet observations come from simulator screens with sample Macs. The Mac observations come from native views with sample controls. Automated checks cover changes in state, permissions, access and target identity. A sample screen cannot establish how a physical device handles a push, how a microphone sounds or how a particular app responds to input.

## Findings and changes

| Area | What the review found | Current experience and next check |
|---|---|---|
| First connection | On an empty phone, the Mac setup address, Share action and pairing instructions compete with the scanner. The scanner is the only large primary button. | Keep Scan the Code within reach. Test a first connection with camera access denied and the typed code path. Measure how often people need help finding Pair Device on the Mac. |
| Returning to work | Recent windows are useful because the document title often matters more than the app. Sample data has no app images. | Use the Mac and app artwork when available. Keep the title, app name and accessible fallback when an image is missing. Check two windows with the same title on different Macs and an app with a changed icon. |
| Connection and recovery | A reconnecting Mac also appeared as Checking. The two statuses gave no reliable indication of which one to follow. | The first Mac in the phone list can show its reconnect status, route, attempt and Cancel together with recent windows. Keep a separate progress card if the target is elsewhere or filtered out. On iPad the header replaces Connect with Cancel for that Mac. The other Mac keeps Connect. The sidebar names the Mac that is reconnecting. A network wait still has its own message. |
| Choosing a display | A display change was hard to find during a session. Two displays can have the same name. | Open the Vetro button. The row above the tools shows the displays with an explicit selection mark. The list layout supports more space for labels. Duplicate names get a number. A pending change disables a second switch. Check two physical displays of different scales and remove one during a switch. |
| Controls for this Mac | The large phone showed only the icons of the last row above End Session. The tablet had room for the labels. | Put sharing switches first, group transfers, power actions, controls and management, and keep End Session separate. The revised phone screen shows the last row. At the smallest text size, shorter gaps leave room for an approval. The edge above a message aligns to a screen pixel. At large text sizes, allow scrolling and check the last button by touch and VoiceOver. |
| Finding Ask | Search results could put the Ask action under the keyboard. A microphone next to a blank editor gave no example of a useful first request. | Ask Vetro sits above menu matches and opens an editable draft. Show Me can start from an example. Review & Act shows the proposed steps. Dictation changes the draft. The person starts the search and approves each change separately. The Mac panel works without pairing. During a session it explains how to use the connected device. |
| Questions about controls | A list of names did little to answer a question about the window. Several displays can have a control in the same corner. | Use Explore to ask where a control is, how many controls of one kind the app reported or which switches were on. The answer includes matching controls and their positions. Refresh reads the window again. A speaker button reads the answer aloud. Edits, Pause and Stop end speech. |
| Model download | A network interruption could cost a second full download. | Pause saves the bytes received on the Mac. Resume asks the file host for the rest. A server that returns the whole file starts a fresh transfer. Vetro checks the full file before it replaces a model. Discard clears the partial copy. |
| Picking the right control | Two nearby checkboxes had overlapping numbers. The names alone could also be ambiguous. | Space the numbers outside the controls and connect them to the corresponding outlines. Keep a numbered list with role and location. On the Mac, Explore groups controls by kind and identifies partial results. Hover and keyboard focus show the target. |
| Reviewing a change | The first Mac review repeated the request and hid Stop below a long list. | Keep Stop above the scrolling area. Show the control, its location and the effect before approval. Pause releases the target. Resume reads the window again. If a search fails, Edit keeps the remaining steps. A lock, changed app or new session invalidates the request. |
| Proving the result | A field could accept a write and remain unchanged. A switch could accept a press and stay in its old state. | Compare character counts without reading the field value. For switches, check the same control again after short delays. Send input once. If a result is uncertain, stop and ask the person to check. A length change alone cannot prove the exact text. |
| Permissions and App Lock | The locked screen hid the Mac picture and request. It offered an explicit biometric unlock. | Keep this boundary on every entry path. A notification can open Vetro. The live request must still allow the action. Keep approval and denial off the Lock Screen. Test a changed biometric enrollment and a revoked Accessibility grant. |
| Connection visibility | The session state was hard to check outside Vetro. | A Live Activity distinguishes control, viewing, pause, reconnect and attention. Stale status asks the person to open Vetro. The lock screen gets no app, document, request or Mac name. Check compact, expanded, disabled and expired states on hardware. |
| Notifications | A delayed delivery could recreate a cleared history item. A removed Mac could remain subscribed while the first setup finished. | Keep up to 100 local events. Show day, time, outcome and unread status. Clear History asks first. Recheck the paired Macs after subscription changes. Cloud alerts require opt-in and the same Apple Account. A background session can also post a generic notice for a new question. |
| Tablet and accessibility | The tablet composer uses a centered sheet above the keyboard. It leaves the edges of the Mac visible, but can cover the target. | Preserve the current compact layout for narrow windows. Test a side inspector for wide windows. Move keyboard focus and VoiceOver to the same target on each step. Compare the inspector and sheet on completion time and mistaken selections. |

## Release checks in priority order

1. **Protect an existing pairing.** Upgrade a second Mac from a public build to the signed build with the shared container. Confirm that the same phone reconnects without pairing again. Check the updater, Keychain access and the microphone prompt.
2. **Follow a real decision.** On a locked iPhone with Vetro closed, trigger a test request on the Mac. Open the generic alert, unlock Vetro, check the target and approve it. Repeat with Deny, an expired request, a different Apple Account, a removed pairing and notifications turned off. Check the histories on both devices. Leave the app in the background during a connected request and count notices.
3. **Check a session on hardware.** Switch displays from the Vetro button, change scale, lock the Mac, reconnect and disconnect. Compare the current display and session state with the Live Activity. Confirm that the activity ends and no old title or preview returns.
4. **Complete a small task.** Find Search, dictate a phrase containing “then”, inspect the literal text, edit one word and confirm once. Verify that the field gained the intended text and Return stayed untouched. Change the window before approval and check that no input reaches the replacement. Repeat with the optional model off, on and unavailable.
5. **Check access and readability.** Repeat the core paths with VoiceOver, Reduce Motion, large text, a hardware keyboard and long translated labels. Check lost network access, a denied microphone and an interrupted language download. Keep a usable typed path in each case.

## Ask from the Mac

Choose **Ask Vetro on This Mac** in the menu bar. Select an app and type a request, or use the microphone to make a draft. Return starts the lookup. Check the app name in the bar. The card above it holds the result and the next decision. A local control review can also show the window title from the app.

Drag the background to move the panel. Choose **Center Above Dock** in the menu to move it back. Click the Vetro mark to fold the idle bar. Click it again to type.

**Examples & Modes** shows actions, guidance, questions and menu search. The optional shortcut in Ask settings opens the bar. During a request the shortcut stops it. The shortcut is off by default and during a phone session. Escape stops dictation or a pending step. A pause releases the proposed control and Resume reads it again.

### Organize a folder

1. Type “Move travel receipts into a folder called Expenses”. Choose Desktop or another local folder. Vetro checks filenames directly in that folder. It skips hidden files, links and subfolders. A request for Q3 receipts looks for those words in the filename. A date alone cannot establish a match.
2. Check the destination, the list of matches and the count. Clear any checkboxes you wish to exclude. The review holds at most 50 matches in a folder with up to 5,000 visible entries. Use a more specific name or a smaller folder if needed.
3. Choose **Create & Move** to create a new folder and move only those files. A name in use stops the operation. Stop leaves any completed moves in place. Check the count and the folder if an operation stops partway.
4. **Undo** is available in the open result. It checks the identities, sizes and modification times of the files, the destination contents and the original names. A conflict stops the restore. Only the new empty folder can be removed. The request expires after two minutes. Leaving the app, locking the Mac, closing the panel or connecting a phone clears the in-memory record.

To create an empty folder, try “Create a folder called Estimates”. To change its name, ask “Rename folder Estimates to Quotes”. Select the folder that contains Estimates. Check the old and new names, then choose **Rename Folder**.

Try “Move receipts from Downloads into a folder called Finance then open Calculator”. Vetro offers **Search Downloads** before it reads filenames. You can name Desktop, Documents or Downloads, or choose another folder. Put a title such as “Notes in Documents” in quotes to keep the entire name.

After a move, **Continue** checks the files, keeps the changes and opens the next review. **Undo** restores the files and ends the plan. A partial move cannot start the next step.

Undo puts the name back if the folder still matches the review and the old name is free. Vetro skips hidden folders, links and app packages. File actions are local to the Mac. A phone request cannot start or approve one.

### Open an app or switch to it

Choose the app name in the bar to put it first in your draft. Search for an app by name. **Switch** brings a running app forward. **Open** starts an installed app. Vetro shows the icon and keeps the rest of your draft. Try “Switch to Preview then Next Page” with Preview already running.

Try “Open Calculator” for an installed app. A name must match one running app or one app in Applications, System Applications or System Utilities. Vetro shows the path before approval. For a new launch it checks the signature, app identifier and installation again. It waits for macOS to report the expected app in front.

Continue starts a new lookup in that app. Each action still needs its own approval. Another change of app ends the plan.

Try “New Window then menu Save”. If an app has no front window, Vetro can still look for a known navigation command by its exact menu title. The word “menu” asks for a specific command. Two matching paths need a choice. Use Menus to browse partial matches and see shortcuts.

### Choose another window

Click the app name and choose **Other windows**. You can also type `Choose a window then Preview` or `Switch to window “Summer” then Preview`. Check the title, size and position before you choose **Bring Window to Front**. Vetro looks for the same window again and checks that it came to the front.

Before the next step, Vetro checks that the same window still has focus and its title has stayed the same. A new dialog, a renamed window or a lock can stop the switch. Two windows with the same title and frame stay out of the list.

### Move a window and restore it

Ask “Put this window on the left half”, “Centre the window”, “Maximize this window” or “Move this window to display 2”. Compare the window title, display numbers, positions and sizes. Move Window applies the change.

The result offers Restore after Vetro sees the new position and size. Restore checks that the same window still has that frame on the same displays. A manual move, a renamed window or a display change stops it. Closing the result ends the chance to restore.

Try “Tile this window left then find the Preview button”. **Continue** checks the window and keeps its position. Explore can then point to Preview. **Restore** ends the plan.

### Put two apps side by side

In **Review & Act**, try “Open Notes and Calendar side by side on display 2”. Without a display number, Vetro uses display 1. Use “Tile Notes and Calendar side by side” to use only apps that are already running. You can also place one window with “Tile this window right on display 2”.

Check both app icons and the display number. Choose **Review First Step**. You approve each app switch and each move. Vetro can wait up to one second for a new window to respond. It never repeats a move to find out whether it worked.

**Restore** puts the current window back and ends the request. **Continue** keeps that window in place. If the second app cannot fit, the first stays where you left it. A change to the displays or app access stops the request.

## What the assistant can answer

On the Mac, open Ask Vetro on This Mac from the menu bar. Choose Explore under Examples & Modes. Leave the field blank to browse. You can also ask directly. Try “How many buttons?”, “Where is Search?” and “Which switches are off?”.

Select a result to highlight it. Use All Controls to return to the list. Ask reports the controls the app exposed at the last check. The list can include a control behind another window. Refresh after the window changes.

If a field and a button both say Search, ask “Find the Search field” or “Where is the Search button?”. Use quotes around the whole name if it includes the word “button”.

Explore accepts a small set of English question forms and can filter by a control name in other languages. A partial reading gives a lower bound. An unknown switch state cannot count as off.

The current answer uses control names, roles, positions and switch states. It cannot answer questions about document text, account details or field values. The optional model can suggest a target for review. It cannot press a control on its own.

With **Read Button Labels** on and Screen Recording allowed, Vetro can also check the image of an unnamed button for an exact label. It only checks small, visible buttons in a supported app window. A single match gets a highlight. You click the button yourself. A web page, a dialog, a covered button or a second match prevents a highlight from that image.

## Prepare Ask on this Mac

Choose **Show Guide** in Ask settings. The page has three rows: Accessibility, the speech file and a key to talk. Allow Accessibility for the apps you want to use. The key stays off until you click it. You can leave the microphone off and type every request.

In Ask settings, keep exact names, choose Apple Intelligence or download the optional model. The Mac checks the file before loading it. **Try Sample** uses a made-up calendar and looks for Today. It reads no real window.

For pictures, choose **Qwen Vision** in Ask settings or download it when you ask for an object in a picture. The two files need 2.28 GB. You can pause, resume or remove the download. You can use it with any choice of text model. Downloading the files takes no picture.

Turn on **Prepare the Model at Startup** to run this sample as Ask starts. The model stays in memory for the first request. A higher suggestion threshold can leave more requests without a suggestion. The score measures the preference of the downloaded model for a choice. It cannot tell you whether the choice is correct. You still review each action.

Choose **Check Now** for a model update. You can turn on a daily check in Ask settings. A check contacts Hugging Face. Your request and the contents of your screen stay on the Mac.

Review the date and size before you download. Vetro keeps the current model available until the new one passes the file check and the Calendar exercise. You can pause, resume or discard an update.

Open the bar and bring a familiar app to the front. Open **Examples & Modes** and choose **Try Explore**. Select a name to highlight it. Then ask for a step in Review & Act. Click Stop to end it.

## Work through a request

The Mac accepts up to 20 steps. The phone accepts up to five. Each review covers one step. A change of app stops the plan unless you approve a switch. A request from a phone needs a check of the person on that phone. During a session the phone controls the Mac.

| Try this on the Mac | What to check |
|---|---|
| Find “summer then winter” in the document and show me the next match | Vetro keeps the words inside the quotes together. Check the Find field before adding text. Vetro leaves Return to you. |
| Open Notes and create a note saying Book train tickets then call Kim | Check the app and New Note. Choose the body field and review the text. The word “then” stays in the note. A missing menu lets you edit the request. |
| Draft an email to Sam with subject Travel saying See you at 9 | Check New Message, then review the recipient, subject and body separately. Change the window before approval to check that the request stops. You send the message yourself. |
| Which task is due first? | Read the visible rows once. Check the original row numbers and all tasks that share the first date. Try “Latest time” on a list of times. A missing date or a partial list stops the comparison. |
| Who owns Book studio? | In a table with Task and Owner headings, allow one reading. Check the name against the source row. Select the row to highlight the exact value. Try a second task with the same name. Vetro should ask you to check the table. |
| Fill the Location field with Room 4 | Dictate the whole phrase. Only a field with a matching name can receive the text. Two matching fields need a choice. To add a step after the value, put quotes around the value. |
| Play the lecture more slowly | Look for a slower speed or the playback speed menu. The faster option must stay out of the result. |
| Add text to Search | A blank draft needs a named field. Enter the words, check the field and approve once. A button called Search cannot receive the text. |
| Open Calculator and add 2 and 2 | Check the app and each key. These steps use the buttons in Calculator. |
| Click Preview next to “Rail” | Allow a single reading of visible labels. Two matching rows or a changed label stop the press. |
| Scroll down near Preview | Vetro looks for the scroll area that contains Preview. The review gives the current and proposed positions. |
| Search for “C++ and Swift” on GitHub in Safari | Check the browser and the full HTTPS address. Opening it sends the query to the site. A redirect or missing load signal leaves the page for you to check. |
| Open example.org in Firefox | Check the browser name and installation path. A missing browser stops the request. |
| Review the results | Select a link. Check its address and the browser before opening it. Vetro checks the link again. |
| Export as PDF | An exact menu title can open a review. Two paths need a choice. A protected command stays with you. |
| Show a wider area | Check that the target says Zoom Out. Ask recognizes zoom and page directions in several languages. |
| Switch to the monthly view | A calendar tab or button can match. A switch for weekends cannot replace the requested view. |
| Show subtitles | An active Captions switch stays on. If the switch is off, Vetro offers a review. |
| Skip this track | Check for Next Track or Next Song. A request for a song cannot choose the next episode. |
| Pausa la reproducción | The request can match Pause. If only Play is available, the model cannot use it instead. |
| Reapply the last change | Look for Redo. A missing Redo button cannot turn this into Undo. |

**Preview the next step automatically** can start a fresh lookup after a verified app switch, window switch, control switch, scroll, text insertion or page load.

After a press, Vetro can preview the next button if two readings show the same new controls in the same window. When only a toolbar has appeared, it waits briefly for the rest of the window. You approve the next action separately.

If a button moves before approval, Vetro checks its identity and the document. Select the button at its new location and review the action again. A duplicate, a cover or a different document stops the request.

Pause releases the current target. A click, scroll or key press in another app can also pause a review. Vetro ignores pointer movement and scrolling from momentum. It reads no key text. Resume reads the window again.

To change direction, choose **Pause** and **New Request**. Type a different request. **Resume** keeps the original plan and checks the app again. **Review Instead** discards the old plan and starts a fresh lookup. You can also enable **Pause and Type** in Ask settings. Then hold Option with your Ask shortcut to open this field during a review.

Pending text insertions and requests from a local tool end when you take over. Stop cancels the remaining steps. An uncertain result never causes a second press.

If a control is missing, use **Scroll & Look Again**. When a native app offers one **Load More** or **Show More** button, you can also review a press. After the list changes, Vetro looks for the original control. These options share a limit of six attempts.

Some apps hide page controls from Accessibility until you ask for them. If a search misses a button, choose **Find Page Controls** when available. Vetro checks the same window and title. It waits a few seconds for the page and ignores buttons in the toolbar. Use the highlighted page button yourself. Vetro keeps the later steps.

This lookup can briefly change how the app reports its controls. If Vetro changes the setting, it tries to restore it even if you stop. If the app refuses to restore the setting, Vetro warns you and stops the request.

If the suggestions miss a control, choose **Other Controls**. Type part of the name. The filter leaves your request alone. Check the position and choose a result. For a draft, only fields appear. **Edit Request** lets you change this step and keep the rest.

With Apple Intelligence or the optional local model, open **Examples & Modes** and choose **Plan**. Try “Center this window and read the visible text”. Review the list or choose **Edit Steps**. Each change needs approval. Read asks separately before it reads the window. Plans cover navigation, window placement and reading. For other requests, use Review & Act.

To plan in another app, try “Open Photos then fit the image to the window”. Check the app name and path. After you approve the switch, Vetro checks the active app and plans with the controls it can find there. A missing control can prevent a plan.

For a task across two apps, try “Show a preview then switch to Photos and fit the image to the window”. Check **Goal 1 of 2** and the list under **Plan after this window**. Use **Edit Goals** to change what comes next. Review the first step, then approve the switch when you are ready. Vetro plans the second goal in Photos. The model can suggest up to eight steps in each window. The whole request has room for 20 steps including app switches.

When the window has one eligible Preview button, Vetro can suggest it directly. You still review the button before pressing it. If two controls share a name, try **Explore** to see their locations.

**Find in Window** can look for visible text or a picture after you choose what to read. Pick a row to highlight its location. After you use the control yourself, choose **I Did This Step** to continue a plan. This also works during a pause. Continue checks the app and starts a fresh lookup. A picture match alone cannot press a button.

For a row in a Mac app, choose **Check Row Controls** when available. Vetro looks for buttons and tabs beside a unique label. It can also match a scanned name to a control at that location. Select a control to review it. You still use a guarded control yourself.

### Read text and pictures

With either local model, try “Summarize this window”. Choose **Explain Text** to use visible text. For a page in a picture, **Explain Scanned Text** gives the model only the words the Mac recognizes. Open **Source text** to check the answer. Choose a row to see its location. On a Mac with image support, **Explain Image** gives Apple Intelligence one window picture. Check the answer before you rely on it.

If the model declines the request, **Reading Options** returns to the choice of sources. **Scan Window Image Once** can find printed text even when the model gives no answer. A lock or a change of window clears the reply.

For a ticket in a picture, ask “Which platform do I need?” and choose **Ask Qwen Vision**. This gives the model one picture of the current window. Check the answer against the ticket. Screen Recording must be on. Vetro skips a window if it detects a field or a dialog.

Try “Where is the camera icon?” and choose **Locate in Image**. Vetro checks for a single match. It asks for a description of that part of the picture without giving the model the name of the target. The small diagram shows the possible location. **Highlight** checks the result again and shows the area in the app. You decide where to click. For best results, give a short name in English. If you see two similar icons, add a color or try **Explore** for their control names.

Try “What color is the circle?” or “How many red bars are there?”. Choose **Find Colors & Shapes** to check one image without a model. Each match has a swatch, a position and an estimated color code. Select one to highlight it in the app. Type “blue” or “red bars” to filter the same results. **All Shapes** clears the filter. The scan works best on separate shapes with a solid fill. Check the window for small marks and faint colors.

Choose **Read** and enter “Total rail” or “When does the train arrive?”. Allow one reading of visible labels. Edit the filter to narrow the rows. A total needs one clear amount per row and a single currency. If Vetro read only part of the window, it omits the total.

Ask “Read the second row” or “What does row 2 say?”. The numbers follow the visible rows from top to bottom. For a receipt list, try “How much did I spend on rail?” or “Which is the largest expense?”. Ties show all the matching rows. A list with a total or subtotal among the matches needs a manual check.

A suggested answer points to an actual row. Choose **Read Aloud** to hear the result. If the question has a following step, **Continue** checks the window again. You can read an answer without approving a change.

Choose **Scan Window Image Once** to check text inside pictures. Vetro can suggest labels for images. Image recognition can miss an icon or give the wrong name. The picture can contain private information.

A detected field, a question or an incomplete window check blocks capture. During a supported review, the menu on the bar can also show a small window picture for ten seconds. A change of step clears it.

### Speak and stay in control

Apple Speech is the default. Download **Whisper Base** in the setup guide for a second choice. Select it under **Dictate With**. It needs 148 MB. Once installed it works offline. Removing it restores Apple Speech.

In Ask settings choose **Customize**. Select the microphone, language, speed and voice. You can hold the microphone, stop after a pause, start a listening period for “Hey Vetro” or dictate until you stop.

Check the line below **Dictation language** before you try Apple Speech. It checks the speech files for the chosen language without opening the microphone. Choose **Download Language** if needed. You can cancel the download or try again after a failure. Vetro keeps typed input available.

On a microphone with several channels, Vetro selects a channel with a strong signal. With **System input**, Vetro can try to reconnect after a change during continuous listening, a wake phrase session or dictation that ends on a pause. It checks the target app again. Say “Hey Vetro” again after it reconnects in wake mode.

When you choose a specific microphone, Vetro stops if it disconnects. After three seconds of digital silence, the card asks you to check mute and Sound settings. The bar shows the input and its level. The card keeps the words it heard and shows the current phrase in a lighter shade. Losing microphone access ends capture and removes the words from that recording. Text you typed before dictation stays in the draft.

The wake phrase works after you start the microphone. Vetro does not listen at login. Speech corrections can replace a name in a spoken command. They leave text for a field alone.

**Preview requests after dictation** starts a lookup when the final words arrive. On a review card you can also choose **Voice controls**. Say “pause”, “resume” or “stop”. The microphone button ends listening. A spoken answer cannot approve a step. A lock or change of app ends the request.

When two to five controls match, say the phrase beside the one you want, such as “Choose two”. Check the highlighted control before you approve the step. The phrases follow the selected speech language in English, French, German, Italian, Portuguese, Spanish, Chinese, Japanese, Korean and Russian. Speech recognition depends on your chosen engine.

With Whisper Base, Vetro checks a short command more than once. If it hears two different commands, the review stays in place. If it misses a short word twice, it can try again for Stop or Pause. This extra check cannot resume a task or select a choice. In two sets of test recordings, Vetro still missed one request to resume in Spanish and one pause each in Italian and Chinese. Use **Stop** or Escape if the microphone misses a command.

**Speak answers automatically** starts off. Turn it on to hear control names, app help and summaries of text you approve. A suggested answer can include one matching row. Vetro waits for the full explanation before it speaks.

**Automatic** tries to match the voice to the answer. For a short answer such as a number, it uses your dictation language. Choose a voice by name to keep it for all answers. **Preview Voice** plays a sample at the selected speed.

Anyone nearby can hear it. Use **Stop Reading** for silence. A change of question or a lock also stops speech. Vetro keeps automatic replies off while it listens or reviews a request from a local tool.

### Choose access and history

Choose **Show Me only** for apps where you want guidance. Exclude an app to keep Ask out. A local tool cannot widen this access.

The pointer settings change the outline, glow, color, size and motion. With pointing enabled, put the pointer over a control and use the Ask shortcut before saying “What is this?”. You can also ask “What does the Preview button do?”.

If the app supplies help for that control, Vetro shows it and offers **Read Aloud**. It skips fields, dialogs and web pages for this lookup. The Tag style names the action beside its target. Try each style in the Pointer preview.

Action history starts off. Choose one, seven or 30 days to keep up to 100 entries on this Mac. Each entry holds an identifier, time, kind of action and result. Requests, control names, pictures and field text stay out of this history. Clear it or turn it off to remove the entries. The optional timing display uses the last 20 lookups in memory.

## Connect an assistant

Open **Settings** → **Ask** → **Connect an Assistant** and choose the assistant. For Codex, OpenCode and Claude Code, copy the command and run it in Terminal. For Cursor and Visual Studio Code, choose **Add or Remove for Me**, and review the settings path and the Vetro entry. A different entry with the same name needs your attention. A file that changed since the preview needs a new review.

Start a new session of the assistant and ask for something in one app. Then click a window of that app, open Ask Vetro and choose **Connect an Assistant…** in its menu. For more than a look, turn on **Allow proposals for actions** before you click **Connect**. The first request waits 2 minutes for this click. Stay in that app, because another app in front ends the connection. `ask-contract.md` has the rules.

The helper uses a local socket. Access starts read-only and ends after one, five or ten minutes. Choose **Assistant** to limit requests to one name. The assistant supplies that name.

Vetro checks the signed helper and accepts only one helper process. It cannot verify the service behind that process. A client can send what you share to another service. The menu bar and **Connect an Assistant** show the current connection and offer **Disconnect**.

| Tool | What the person reviews |
|---|---|
| `look` | Control names or filtered menu commands. The window option puts visible rows and controls in reading order. Reading text and sending it are separate decisions. |
| `click`, `type`, `scroll` | The named target and change. A control reference expires after 30 seconds. An action consumes the references. A scroll can name a control in the intended area. |
| `press` | A supported navigation command in the current app menu. |
| `open` | A named app or HTTPS destination. An app change ends the old access. |
| `drag` | One stroke inside a single identified drawing area. Moving the area or covering the path can stop it. |
| `screenshot` | A separate capture request followed by a preview of the exact image to share. Image requests start off. |
| `stop` | Cancel the pending request. The helper has no command to approve a step. |

Enable proposals, destinations, drawing or image requests only when needed. Disconnect from the bar or the Mac menu. A locked Mac, password field or loss of permission also ends access.

## What remains beyond this build

Start with a repeatable task in one window. Track correct completion, wrong targets, manual corrections, time to first useful result and whether Stop prevented the next action. Treat wrong-target input as a release blocker. Count explicit refusals separately from successful tasks.

Check cold launches, menu names in each language, changes of display scale and the smallest size each app accepts. Test button labels on a real Retina display. Check speech with headphones and speakers. Use a signed helper to test a disconnect during a review. Confirm that the real app, browser and drawing area still match the review at the time of action.
