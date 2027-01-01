# Ask Contract

This document gives the rules of Ask (`#266`). A person types or dictates a request. The Mac finds a step. The person approves it on the device where they asked. On the Mac, they can choose approvals for destructive steps only. `desktop-conversation-contract.md` has that list.
`docs/adr/0022-ask-finds-one-step-and-a-person-approves-it.md` holds the decisions. `approval-contract.md` holds the rules of each approval.

## Parts

- `Sources/AskEngine` is pure. It holds the words, the finder, the rules for the finger and the state of a task.
- `Sources/AskModelApple` is the port to the built-in Apple model. The 1.0 release uses exact names. The development branch offers this model when the owner selects it.
- `Packages/VetroLocalModel` runs the optional text, vision and speech models on the Mac. The owner chooses which models to download and use.
- `Sources/Commander` holds the memory of a conversation, the follow-ups and the skills. `desktop-conversation-contract.md` has the rules.
- `AccessibilityReader+Screen.swift` reads the controls of the front window, and it prepares one press or one text.
- `HostSessionController+Ask.swift` runs a task. `AskPane.swift` turns Ask on and off, and `AskAdvancedSheet.swift` holds the rare choices.
- `WorkspaceStore+Ask.swift` holds the state on the phone.

## Voice control in Vetro 1.0

1. End any remote Session. Open **Ask Vetro on This Mac** from the menu bar. The card shows nine facts in three groups: what Vetro reads, what stays on this Mac and what you decide.
2. Choose **Turn On and Talk**. When macOS asks for the microphone, click **Allow**. A missing speech file comes first, with its progress.
3. Say “Open Notes”. The card shows the step. Press Return or click **Do It**. Exact names work without a planning model.
4. If several controls match, say “the first one” or select a row. Check the highlight. Only **Do It** lets Vetro perform that step. For a manual step, click the highlighted control yourself.

**Settings** → **Ask** also turns Ask on. The page after that has three rows: Accessibility, the speech file and a key to talk. The key ⌃⇧Space is off until a click, because some code editors use it.

**Have a conversation** is the first choice. `desktop-conversation-contract.md` holds its rules. The other ways are in **Settings** → **Ask** → **Advanced** → **Voice**. They are **Hold to talk**, **Stop after a pause**, **Start and stop manually**, **Listen until stopped** and **Wait for “Hey Vetro”**. In these ways, the microphone button of the bar hears “pause”, “stop” and a number while a card waits. A lock or a change of the front app stops capture.

## Test optional models and phone requests

1. Open Ask in the Mac settings and turn it on. Open Advanced and choose how it finds controls. Exact names work without a model. **Only Point, Never Press** marks a control for a click and never presses it.
2. For Apple Intelligence, check that the Mac says it is ready. For Qwen, choose Download and wait for verification. Select the model after the download. Remove deletes the weights and restores exact matching if that model was in use.
3. On the paired iPhone or iPad, open Commands and choose Ask Vetro. Type a request, or tap the microphone in the field and speak. The speech files are on that device. Tap the microphone again and check the text. `voice-phone-contract.md` has the rules of this microphone.
4. Try `Preview then Search` in a window that offers these controls. Check the numbered steps. Only the current step goes to the Mac after the biometric check. The Mac reads the current window again for each request.
5. Check the proposed control, the app and any text. Approve one action, or stop. Continue starts a fresh check for the next step after a confirmed action or a switch that already has the right state. A block or a lost connection discards later steps.

Qwen for text and planning uses 2.5 GB. Qwen Vision uses two files with a total size of 2.28 GB. Whisper Base uses 148 MB for offline speech. Each download is optional. The Mac checks each file against the size and SHA-256 digest in the app. It keeps the files in Application Support. Hugging Face sees the file request and network address. The Mac sends no request text, screen label, picture, recording or transcript to the file host.

Choose **Check Now** to look for a new Qwen model. **Check for Model Updates Daily** starts off. When enabled, the check runs at startup and once a day while Ask is on and the model is present. The Mac checks the publisher, repository, file name, date and size. Each update needs approval. The Mac checks the revision again and verifies the file against the digest for that revision. It runs a sample request before it switches files. A pause or a failed check leaves the current model available.

To test the optional model on a Mac, run the following command. This test downloads its own copy, asks it to find Today on a sample Calendar screen and removes the file. It leaves the model and preferences of the installed app alone.

```sh
VETRO_TEST_DOWNLOAD=1 swift test --package-path Packages/VetroLocalModel -Xswiftc -warnings-as-errors
```

### Ask on the Mac

Choose Ask Vetro on This Mac from the menu bar. You can use it with no phone, Pairing or Session. Bring the app into view and enter a request in the floating panel. Find Step reads the front window with Accessibility. The panel stays above the app. It does not start screen sharing.

There is one field and no choice of a mode. The words decide how Ask answers:

| Words, for example | Answer |
|---|---|
| “Press Save”, “Open Notes” | A step for review |
| “Where is Search?”, “Which switches are on?” | A list of controls, and nothing is pressed |
| “Read this window”, “Which task is due first?” | A question for your consent, each time |
| “Menu Print” | The menu command for review. With no exact name, the card offers **Search the Menus** |
| “Show me how to …” | The place of each step, and you click it |

After a miss, the card offers the other ways as verbs. They are **Show Me Where It Is**, **Read This Window** and **Search the Menus**. With a model, there is also **Make a Plan**. A verb holds for one request. The next request starts in the one field again. No word moves a request from a list, a text or the menus to a press. **Only Point, Never Press** in **Settings** → **Ask** → **Advanced** stops each press.

The empty field shows six examples in two groups, Do and Find. The first one fits the app in front when a built-in skill of it needs no words.

With Apple Intelligence or the optional local model, choose **Make a Plan** after a miss. The plan holds the rest of the request, also its later apps. Ask first checks for one named navigation control. A single eligible match gives a plan with one step. A duplicate, field or protected match stops the plan. If no name matches, the model can suggest up to eight steps from a list. It must choose the same steps when the list is in reverse order. Ask checks for unknown steps, repetition and conflicting directions. It checks the window again before Review Suggestion or Edit Steps. Review each change separately. For a draft, ask for that one step.

To plan across apps, name each switch and give the next app its own goal. Try “Show a preview then switch to Photos and fit the image to the window”. Ask shows the later goals and gives the model only the current goal. Review each app switch. Ask checks the new window before it proposes steps there. **Edit Goals** lets you revise the remaining work. The 20 step limit includes app switches. A change of model, access or front app can end the request.

If an AI suggestion misses the control, choose **Other Controls**. Ask reads the same window again. The filter changes the list and keeps the rest of the request. A typing request can offer only text fields. A named field still needs a match. Edit Request keeps the later steps.

For a question, **Explain Text** lets the selected model read visible labels and image descriptions once. **Explain Scanned Text** uses the text that the Mac can read in a picture. The model gets only those words. On a Mac with image support, **Explain Image** gives Apple Intelligence the picture itself. Each picture needs Screen Recording and a complete window check with no detected field or dialog. Vetro checks again after capture. A refusal gives no answer. Only the person can choose another source.

**Ask Qwen Vision** lets a separate model read one window image on the Mac. It also works with exact control names. Downloading the model gives it no access to a window. Each picture needs a separate choice. Ask checks the window again before it finishes the answer.

For “Where is the camera icon?”, choose **Locate in Image**. The model must report one match. It then gives a location. Ask checks the description of that part of the picture without telling the model which object to expect. For a single mark on a plain background, Ask can use its edges to refine the outline. **Highlight** checks the window, access and current result again. A location can be wrong. It cannot become a click or an approval.

The reply appears as it arrives. It can contain mistakes. It cannot supply steps, addresses, keys or text to an action. Read Aloud uses only a complete reply. Reading Options discards the reply. A change of model ends the request.

**Find Colors & Shapes** checks one picture on the Mac without a model. Ask can mark solid circles, squares, rectangles and bars. Each result gives a position and an estimate of the color. A scan can miss small, faint or adjoining shapes. A partial scan gives only a lower limit on the number of matches. Selecting a result highlights the area. It cannot press a control.

Choose the app name to search running and installed apps. **Other windows** requests the titles and positions of windows in the front app. The person reviews a window switch before it happens. A different front window, an open dialog or a change to the target can stop the switch. The Mac checks which window came to the front. Before it starts the next step, it checks the window and its title again. A change ends the plan.

For some common commands Ask also recognizes a phrase or a translated control name. It can match a page direction, a zoom direction, a text size, Undo, Redo, a number format or captions. It uses native controls for those matches. If the control is absent, a model cannot substitute the opposite command. A request to see a person needs a choice. A caption switch that already has the requested state stays in place.

For a new note, document or message, Ask looks for the exact menu command in the current app. The owner reviews that command. After the new item opens, the owner chooses a named field and reviews the text. With no quotes, the words after “saying” form one draft. Put quotes around the draft to give another step after it. A missing command leaves the draft available to edit. A website address inside the draft stays text.

A message can also name the recipient and subject. Try “Draft an email to Sam with subject Travel saying See you at 9”. The plan has New Message and three separate text reviews. The app must offer a matching field for each part. If a field is missing, Ask stops and lets the person edit the request. A model cannot choose another field. A new window or title ends a series of message edits. Ask leaves Send and Return to the person.

Quotes are not necessary for a field with an exact name. “Type 3 in Quantity” adds `3` to that field. All words before the name of the field stay in the text, also “then” and the names of commands. With no such field, the person chooses one. The review shows the exact text, and the person can change it there.

A request that starts with “stop”, “pause” or “end” never proposes a control that starts something. It can turn a switch off and never on.

The same checks apply to named fields in a form on the Mac. Try “Fill the Location field with Room 4”. With no quotes, all words after “with” belong to the value. To give another step, put quotes around the value. If two fields have the same name, choose one and check the whole text before approval. A different window ends the series even if it has the same title. For nested quotes, the outside pair marks the full draft. The draft stays out of model requests for a field.

For a song, episode, chapter, message or card, a request for the next item must match the same kind of item. A missing Next Track cannot turn into Previous Track or Next Episode. Ask also distinguishes Play from Pause and Start Recording from Stop Recording. These rules do not extend the list of buttons that Ask can press.

Ask checks the direction of a speed change, a turn, a sort or a timer change. It distinguishes a reply to the sender from a reply to everyone. For a switch, Ask checks its state. Missing or ambiguous controls need a decision from the person.

For a calendar view, Ask checks the requested day, week, month or year against the available views. A switch for weekends cannot stand in for a month view. For a location question such as “Find the Search field”, Explore uses the control name and kind together. It cannot press a result.

An answer in Read or Explore can also come before another step. The next step waits for Continue. Continue checks the same window and title. A change of window before Refresh stops the text read. Explore keeps the window reference through Pause and Resume.

For a request to read a numbered row, the number refers to the last visible list. Ask refuses a position in a partial list. The highest and lowest amounts include all ties. A partial list, mixed currencies, an unclear amount or a row marked Total or Subtotal prevents a calculation. A model cannot substitute a different row for a missing number.

For “Which task is due first?” or “Latest time”, Ask checks all visible rows. It keeps the original row numbers and all ties. A full date can use the year, month and day in that order or the English month name with the day and year. Relative days must stay in a separate list. Mixed date and time detail, two dates in one row or a partial list stop the comparison. A model cannot supply a missing date.

For “Who owns Book studio?” or “What is the status for Rail?”, Ask checks the headings in the first visible row. The first column must have one row with the requested name. Each row must align with the headings. Ask shows the value and its source row. Selecting the row highlights the cell. Read Aloud gives the row name, heading and value. A partial table or an unclear match stops the lookup.

The Mac can move a window or organize files before another step. Continue checks the result and ends the option to restore it. The next action still needs its own approval. Undo or Restore ends the plan. A new window position, a different display list or changed files stop the next step.

A side-by-side layout names two apps and a display. The first app gets the left half. The second gets the right half. Vetro checks both apps and the display before it offers the layout. An app switch and a window move each need their own approval. A request to tile two running apps cannot launch a missing app. Restore applies to the current window and ends the request.

The blue outline shows the control. If the Ask panel covers the control, move the panel aside before you approve the step. Choose a suggestion before you approve it. With **Only Point, Never Press**, click the control yourself.

During a review, a click, scroll or key press in another app can pause the step. Vetro checks the source of the event. It reads no key text. Resume reads the app again. A pending text insertion or local tool request ends on this input.

Hold Option with the Ask shortcut during a review to pause and type. The Mac releases the target and keeps the current request. Resume reads the window again. Review Instead discards the paused steps and starts a new lookup. A pending text edit or a request from a local tool cannot use this shortcut. The regular Ask shortcut still stops work.

Stop or close the panel to cancel. A lock, a password field, a change of app or a new Session ends the request. Before each action on a control, the Mac checks the control, the app, its focused window and the permission again. When a review includes the window title, the title must also match.

### Dictate on the Mac

In **Microphone and Language**, Vetro checks whether Apple Speech has the files for the chosen language. This check does not open the microphone. Turning Ask on starts the download of a missing file. You can cancel it or try again if it fails.

To use the other engine, open **Advanced** → **Voice**, download Whisper Base and choose it as the speech engine. Both engines use the chosen microphone. A change of app or a lock ends capture and clears the recording draft. This also applies during recovery after a microphone change. Remove the speech model to return to Apple Speech.

Voice controls can select a numbered choice, pause, resume or stop a review. They cannot approve it. For these commands, Whisper checks the same recording with different amounts of silence. Two readings must agree. Conflicting commands give no result. A choice or a request to resume must match on the first reading. Partial words cannot select a choice. If both readings miss a short word, Ask can try again for Stop or Pause only. A missed command leaves the review in place.

**Speak Answers** starts off. A spoken answer can include control names, help, a total, a suggested row of visible text or a complete explanation. Vetro waits for reading access before it speaks about text. It skips automatic replies during capture and while an assistant waits. With **Automatic**, the voice follows the language of the answer. A short or unclear answer uses the dictation language. You can choose a particular voice instead.

### Dictate to a Mac app

1. Enable Skydive in ChatGPT on the Mac. Check the shortcut in Settings → Integrations → Skydive.
2. Share a display with the paired phone. Open Commands and choose Dictate to a Mac App. Use Change Shortcut to match the Mac. The phone saves the shortcut for that Mac. The Mac presses the key that has the chosen sign on its layout.
3. Choose Open the Text Box. The Mac checks the signature of ChatGPT and opens it. After the reply the phone asks for the shortcut. Check the Mac screen to see if Skydive opened.
4. Tap the Skydive text box in the picture. Return to the same page in Commands. Tap the microphone, speak and tap it again. Check the text and choose Type It on the Mac.
5. Check the text in the Mac app and send it there. Vetro appends one line to the selected field. It never presses Return.

Speech recognition runs on the phone. Only the text you choose to type goes to the Mac. The Mac checks the app and the field again. The person must check that the field belongs to Skydive. Availability depends on the account and the version of ChatGPT.

## Mac

- Read Button Labels in the Picture is off by default. It skips typing requests, web pages, questions, text fields and covered buttons. It also skips a window with more than eight eligible buttons. On a complete native window, it reads the small unnamed buttons from the current shared picture on the Mac. Only a single full label match gives a highlight. This path can never press a button or supply text to a model.
- Ask is off at first. The page before Turn On says what the Mac reads.
- The reader stops after 1.5 seconds or 1500 parts. It then says that it read only a part, and the phone asks the person.
- An open question that the Mac cannot read in full in that time gives no step.
- The reader asks for a text only in an open question, and only for its labels. It asks a switch for its state.
- A control has a name from its title, its description or its placeholder. A control with no name, a control that is off and a password field are not in the list.
- An open question hides the controls behind it. Its text stays on the Mac, and only the check before the press uses it. The front window itself can be the question.
- The Mac does only a step that it knows as harmless. This is a text field, a tab, a menu, a switch, and a button or link with a full name from `KnownSteps`. Examples are Back, Next Page, Close, Cancel, Search and Zoom In, in nine languages.
- A name with a second meaning is not in the list. In Chinese, the word for Close also means Turn Off. In French and Italian, the word for Cancel also means Undo.
- Each other button is a step for the finger. The phone shows its place, and the person taps it.
- In an open question, in a browser and in a window with web content, each button is for the finger. No name is an exception, so Cancel and Close are for the finger too. This holds also for a window that the Mac read only in part.
- A web page says itself what each of its parts is. So a tab, a switch and a menu inside a page are for the finger too. Only a text field of a page is a step. A tab of the browser itself stays a step.
- A second guard looks at the name of a switch, a menu and a tab. A name with a word such as delete, send, share, pay or password stays with the finger, for example "Delete originals".
- `AskFinder` looks for an exact name first, and the longest name wins. A name on a web page never wins against a control of the app. The title of a browser tab is a name of a web page. Between two names on web pages, filler words such as "the" and "button" do not count. With no exact name and no model, the phone says that it found nothing.
- A name that differs in one or two letters gives a choice, not a step. This helps with words that speech heard wrong. A name with fewer than six letters must be exact.
- With a model, `AskFinder` asks it three times: with the list, from its end and from its middle. Different answers go to the person. Even with three equal answers, the person selects the control before approval. The model never gets the text to insert from a quoted typing request.
- A clear word for "on" or "off" decides the position of a switch. A request with both words, with none or with a click changes the switch. A step on a switch says if it turns it on or off. A switch that has the wanted position gives no step. A switch with a mixed or an unknown position stays with the finger.
- The controls of the app come before the controls of a web page in the list for the model.
- The Mac offers a control only when its full frame is in the picture. The point in its center must belong to the control or to a part inside it. A window, a group or a web page around it is not enough.
- When the phone shows only one window, a control of another window gives no step. This holds also for a sheet of that window.
- Directly before a step, the Mac looks which control is on top at the center of the control. A control that another app covers gives no step. The sharing badge and the black windows of Vetro hide nothing.
- Vetro never asks its own windows, because the reader works outside the main thread. `PointOwner` finds the app first, for Ask and for a touch on the picture.
- The Mac looks at the time of the request directly before the press. A step that is not ready in that time gets no press.
- The last look before the press ends after 1.5 seconds, and it looks at the rights of the Session before each part. A slow app then gives no step, and it does not hold the input of the phone.
- After the approval, the Mac looks for the question again. It looks one more time directly before the press, so a new window beside the control also stops the step. A new question, a question that closed or a new part stops the step. Other words on a label, a group or a control also stop it. A bar that moves, a switch that changes and a control that turns on do not stop it.
- A stop counts until the moment of the press. A new picture ends the task before the press. After the press started, the phone gets the result of the press, also after a stop or a touch on the picture.
- A message with the name of a control goes out only while the Mac is open. This holds for a choice, a text field, a step for the finger and the request of a step. When the Mac locks or a password field opens in the last moment, the phone gets the reason and no name. The same holds when sharing stops or the permission goes away.
- A click, a key, a scroll and a touch of the person end the task before the press. A mere move of the pointer does not.
- While another request is open, the Mac offers no step and the phone says why.
- The approval desk of ADR 0020 asks, writes the log line and acts. The log names the kind of the step and the app.
- The text goes into the field with no key press. It goes after the text that is in the field, and the phone says so. The Mac asks only for the number of characters. When it cannot set the place at the end, it types nothing.

## Phone

- The row Ask Vetro is in Commands. With a word, it is above the matches. With no word, it is below the kept and the recent commands. It is there when the Mac knows Ask and takes input now.
- The Mac tells the phone if Ask is on, after the start of the Session and after each change (tag 114, bits 29 and 49). While Ask is off, the row Ask Vetro in Commands is dim and says where to turn it on. The phone then runs no check and sends no request.
- Until that first answer arrives, the phone runs no check and sends no request. The row Ask Vetro keeps its place, its look and its words, so nothing blinks. A tap opens the page of Ask, and its start and its microphone wait for the answer. With a word, the row comes only after the answer, so no row goes away.
- An older Mac sends no such state. The row then works as before, and the phone says where to turn Ask on after the first request.
- The phone cannot turn Ask on, because the page before Turn On stands on the Mac.
- Face ID or Touch ID runs before the first request of a visit goes out, and before each one with Strict. With Strict, Do It starts one more check, because it is an approval (ADR 0034). The phone decides before the end of the prompt if Ask can start, because the background can lock Vetro in that moment. Each test of Ask and of the approvals runs with App Lock on and off.
- The check belongs to its Session. The end of the Session stops the check, and the phone says that the Mac was not ready. So a request never goes to the next Mac.
- Each refused start has its reason in the strip. The reasons are a check with no match, a Mac that is not ready, an open check and a request that is too long. A text that is too long also says so, in the place of the title, and VoiceOver speaks the reason. So the keyboard covers neither the reason nor the last line of the text.
- A strip shows that the Mac looks at the screen, with Stop.
- The panel of a step opens by itself, because the person asked for it. Do It works after 0.7 seconds.
- A frame marks the control in the picture. The picture moves to it, and it zooms in when the control is very small.
- With two or more controls, each frame has a number, and the panel has one row for each. Each row says the place of its control.
- With one control, the phone asks if it is the right one.
- A row and the end of Ask rest for 0.7 seconds, so a tap for something else does not select or close them.
- A frame goes away with the picture that it belongs to.
- At the accessibility text sizes, the panel covers the picture. The person closes the panel of the step to see the frame, and Review opens it again.
- When a step needs text, the phone asks for it. The button to go on is beside the text. A low panel covers the picture, so that the keyboard does not cover the text. The step shows all of the text. Do It works after the end of the text was on the screen, as for each approval.
- A step for the finger shows the frame and a strip, and the picture takes touches. The strip is short, stays away from the frame and says if the person clicks or taps. It covers no key and no tool button. At the large accessibility sizes, it has only the sentence that says where to tap, so the frame stays in view. It goes away after the click.
- Only a left click ends a step for the finger. A tap of the Pencil and a left click of a mouse or a controller are a left click too. A scroll, a hold for the menu and a pinch keep the frame, so the person can look first.
- The frame moves the picture to its place only when no finger, no Pencil and no mouse button holds the picture.
- A step for the finger ends with its Session. The next Session counts its pictures from 1 again, so the number of a picture does not show the Mac.
- While the Mac takes no click, the step waits and the phone shows the reason. This holds for View-Only, a locked Mac and an open password field. The step comes back with the input when the picture is the same.
- `phone-messages-contract.md` says when each state and each end of Ask shows. The frame of a step for the finger shows only together with its strip.
- When a block ends Ask, the strip says the reason and the next step.
- After a lost connection, the phone says "Ask Stopped". When the person approved the step before, it says that Vetro does not know if the step happened. The strip closes together with the card that says No Result.
- With a model on the Mac, the phone says that an AI found the step, and that it can be wrong.

## Test of the model

`AskModelReport` asks the built-in model. It is off by default. This command runs it:

```sh
VETRO_LIVE_ASK=1 swift test --filter AskModelReport
```

It uses made-up screens and requests in `Tests/AskEngineTests/Resources`. It reads no open app.

### Original evaluation for 1.0

The first set of 200 requests selected the rule, and the second set of 100 judged it. The plan permits 2 wrong steps for 100 requests.

| Set | Rule | Right | Wrong | Asked the person |
|---|---|---|---|---|
| First | One answer | 167 | 25 | 8 |
| First | Two answers agree | 152 | 5 | 43 |
| First | Three answers agree | 148 | 3 | 49 |
| Second | Three answers agree | 55 | 6 | 39 |

The rule failed with the second set. So the reviewed 1.0 build has no model (`B23` D14).

### Development checks

The report also runs 100 requests on ten other sample windows in `ask-samples-desktop.txt`. The three sets now help test changes to the matcher. A later release still needs a new set of unseen requests.

The report checks the first choice of control. A correct result includes a refusal if no control fits. A choice between controls counts as a question. The check sends no input. A passing run means the report finished. Read the counts for each set to judge the results.

## Limits

- Each request to the Mac gives one step. A task can hold up to five such requests on the phone.
- The lists of password apps and terminals can miss an app. The texts say "that Vetro knows".
- An editor with its own terminal is not in the list.
- The list of harmless names is short. A button with another name is for the finger, also when it is harmless.
- An app can give a harmless name to a button that does something else. The person must look at each step.
- A disclosure triangle is not a target yet.
- The Mac does not read the text of a dialog in a web page. So no button of a web page is a step for the Mac.
- Nobody tested Ask with 10 real apps, with an M1 Mac or against Siri yet. `B23/S2` lists these tests.
- Rows of a list, text in a document and items of an open menu are not targets.
- Some apps expose page controls only on request. In the Mac development build, **Find Page Controls** offers a separate lookup after a miss. It checks the same window and title and searches only the page. Vetro tries to restore any setting it changed, even on cancellation. A failure to restore it stops the request. Page buttons still need a manual click. The phone and local tools cannot start this lookup.

## Beta

Ask is a beta function. It stays off until a person turns it on. The mark Beta stands beside its name in the settings, in the menu bar and on both start pages of the Mac. On the phone, it is in Commands. One line says what it means: Ask can choose the wrong control, so a person looks at each step. The texts for the App Store do not use the word, because rule 2.2 of App Review sends a beta app to TestFlight.

## Assistants on the Mac

An assistant on the same Mac, such as Codex or OpenCode, can use Ask through the helper `VetroAsk --mcp`.

- **Settings** → **Ask** → **Connect an Assistant** has the steps. Each assistant has one way in and one way out. Codex, OpenCode and Claude Code have a command. For Cursor and Visual Studio Code, Vetro edits the settings file after a preview. A change to that file after the preview needs a new review.
- A connection is for one app. It ends when another app comes to the front, and terminals are never a target. So a person asks in the terminal first, clicks the app and then clicks Connect.
- For this, the first request waits 2 minutes at most for that click. Only `look`, `screenshot` and `open` can start a connection, and only they wait. Codex gives a tool 5 minutes, and OpenCode gives it 12 hours.
- The wait gives the assistant no access. The person still chooses the app, clicks Connect and reviews each request.
- A question of the assistant in its terminal also ends the connection. The tools claim only what always holds: `look`, `screenshot` and `stop` only read, and `type` and `scroll` destroy nothing. A click can reach a web page, so Vetro claims nothing for it, and Codex asks. The page shows the option of Codex and of Claude Code that permits the tools of Vetro from the start. The person decides this in the assistant. OpenCode asks nothing.
- A new connection can only look. Steps, pictures, other apps and drawings each have a switch. Without it, a request ends at once, and the answer names the switch.
- A request belongs to the connection that took it. After Disconnect, it never starts the next connection.
- When two assistants wait at one time, the first one takes the connection. The card and the menu bar name it, and the filter **Assistant** limits it to one name.
- The names of menu commands are in English. In an app with other menus, `press` finds nothing.
- This filter only narrows access. The assistant supplies its own name. A different helper process cannot continue a connection, also with the same name.
- The phone approval of commands is a different function, and it knows only Claude Code (`agent-permission-contract.md`).

## Acceptance criteria

- Given a request from a phone, then the Mac reads nothing before a match of this visit with the biometrics of the Pairing [criterion:ASK-1].
- Given a step, then the phone shows its app, its control and a frame before the Mac does it [criterion:ASK-2].
- Given Do It, then the Mac does that step one time. A changed or covered control gives 0 steps [criterion:ASK-3].
- Given text to type, then it holds only words of the person, and the phone shows all of it [criterion:ASK-4].
- Given a step that the Mac does not know as harmless, then only the finger can do it [criterion:ASK-5].
- Given two targets, no clear target or a web page, then the phone says so before the approval [criterion:ASK-6].
- Given Stop, a lost phone, View-Only, a lock, a password field or a finger, then the task ends with 0 later steps [criterion:ASK-7].
- Given Ask is off, which is the default, then the Mac reads nothing. The phone knows it from the start of the Session and says where to turn it on [criterion:ASK-8].
- Given a step from a phone, then the log has its kind, the app and the result, and no word of the person [criterion:ASK-9].
- Given an Ask message, then it keeps its bytes, its limits, its direction and its bits, 29 and 49 [criterion:ASK-10].
- Given a Mac with no Session, then only a local approval can act on the selected control. A stop or a new Session cancels the request [criterion:ASK-11].
- Given a request in the one field, then its words choose a step, a list, a reading or the menus. No word of a list, a reading or the menus gives a press [criterion:ASK-13].
- Given a miss, then the card offers the other ways as verbs. Each reading asks for consent again [criterion:ASK-14].
- Given each place where a person starts Ask, then it shows the mark Beta and says what it means [criterion:ASK-15].
- Given an assistant on the Mac, then Vetro gives its exact command and the steps to connect it to one app [criterion:ASK-16].
- Given a first request of an assistant with no connection, then it waits 2 minutes at most for the click on Connect. Each other request ends at once, and a step with no permission names the switch [criterion:ASK-17].
- Given a paired phone and bit 39, then the phone can open the signed app and type a line in the selected field. A block or a different field stops the action. The shortcut of the app has the same sign on each layout of the Mac [criterion:ASK-12].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| ASK-1 | `client-ask-start`, `client-ask-refused`, `client-ask-one-session` | `apps/ClientAppleTests/ClientAskTests.swift` |
| ASK-1 | `ask-plan-words`, `ask-draft-voice`, `ask-draft-cancel`, `client-ask-continue`, `client-ask-discard` | `apps/ClientAppleTests/AskPlanTests.swift` |
| ASK-2 | `client-ask-do-it`, `client-ask-old-picture`, `ask-frame-place` | `apps/ClientAppleTests/ClientAskTests.swift` |
| ASK-2 | `ask-picture-frame`, `ask-shown-window` | `Tests/InputEngineTests/PictureFrameTests.swift` |
| ASK-3 | `ask-press-exact`, `ask-press-time`, `ask-press-right`, `ask-press-hidden`, `ask-press-question`, `ask-press-new-question`, `ask-press-limits`, `ask-press-new-text`, `ask-press-moving-bar`, `ask-read-controls`, `ask-unnamed-buttons`, `ask-read-limits`, `ask-read-slow-question`, `ask-point-owner` | `Tests/AccessibilityReaderTests/ScreenReaderTests.swift` |
| ASK-3 | `ask-shared-button` | `Tests/CapturePipelineTests/CaptureStillScreenTests.swift` |
| ASK-3 | `host-ask-refused`, `host-ask-covered`, `host-ask-late-press` | `apps/HostMacTests/HostAskTests.swift` |
| ASK-3 | `host-ask-black-windows` | `apps/HostMacTests/HostBlackScreensSwitchTests.swift` |
| ASK-4 | `ask-typed-text`, `ask-switch`, `ask-switch-words`, `ask-switch-unclear`, `ask-switch-model`, `ask-switch-effect`, `ask-switch-mixed` | `Tests/AskEngineTests/AskFinderTests.swift` |
| ASK-4 | `ask-type-exact`, `ask-read-mixed` | `Tests/AccessibilityReaderTests/ScreenReaderTests.swift` |
| ASK-4 | `ask-type-note`, `ask-text-reason` | `apps/ClientAppleTests/ClientAskTests.swift` |
| ASK-4 | `host-ask-text` | `apps/HostMacTests/HostAskTests.swift` |
| ASK-5 | `ask-finger`, `ask-finger-harmless`, `ask-finger-meaning`, `ask-finger-question`, `ask-finger-page`, `ask-finger-guard` | `Tests/AskEngineTests/KnownStepsTests.swift` |
| ASK-5 | `ask-read-question`, `ask-read-front-question`, `ask-read-web-content`, `ask-read-protected` | `Tests/AccessibilityReaderTests/ScreenReaderTests.swift` |
| ASK-5 | `host-ask-finger` | `apps/HostMacTests/HostAskTests.swift` |
| ASK-5 | `client-ask-finger` | `apps/ClientAppleTests/ClientAskTests.swift` |
| ASK-5 | `ask-finger-touch` | `apps/ClientAppleTests/ContentTouchWireTests.swift` |
| ASK-5 | `ask-finger-session`, `ask-finger-blocked` | `apps/ClientAppleTests/FingerStepTests.swift` |
| ASK-5 | `ask-strip-clear`, `ask-strip-place` | `apps/ClientAppleTests/WorkspaceBannerLayoutTests.swift` |
| ASK-4 | `ask-text-place` | `apps/ClientAppleTests/ApprovalPlacementTests.swift` |
| ASK-6 | `ask-exact-name`, `ask-longest-name`, `ask-two-targets`, `ask-three-answers`, `ask-model-input`, `ask-model-state`, `ask-refusal` | `Tests/AskEngineTests/AskFinderTests.swift` |
| ASK-6 | `ask-page-tab` | `Tests/AccessibilityReaderTests/ScreenReaderTests.swift` |
| ASK-6 | `ask-download-hosts`, `ask-download-cancel`, `ask-download-install`, `ask-local-pick`, `ask-download-digest` | `Packages/VetroLocalModel/Tests/VetroLocalModelTests/ModelTests.swift` |
| ASK-6 | `host-ask-choose`, `host-ask-model`, `host-ask-show-only`, `host-ask-button-text`, `host-ask-no-model`, `host-ask-busy` | `apps/HostMacTests/HostAskTests.swift` |
| ASK-6 | `client-ask-choose`, `ask-panel-choices`, `ask-panel-request` | `apps/ClientAppleTests/ClientAskTests.swift` |
| ASK-7 | `ask-stop-word` | `Tests/AskEngineTests/AskFinderTests.swift` |
| ASK-7 | `host-ask-ends`, `host-ask-pointer-move`, `host-ask-late-stop`, `host-ask-last-right`, `host-ask-press-result`, `host-ask-no-names`, `host-ask-request-ends` | `apps/HostMacTests/HostAskTests.swift` |
| ASK-7 | `client-ask-stop`, `client-ask-rest`, `client-ask-blocked`, `client-ask-both-strips`, `client-ask-behind-job` | `apps/ClientAppleTests/ClientAskTests.swift` |
| ASK-7 | `client-ask-lost` | `apps/ClientAppleTests/MessagePlanTests.swift` |
| ASK-8 | `host-ask-off` | `apps/HostMacTests/HostAskTests.swift` |
| ASK-8 | `host-ask-readiness`, `host-ask-readiness-newest`, `host-ask-readiness-older` | `apps/HostMacTests/HostAskReadinessTests.swift` |
| ASK-8 | `client-ask-off`, `client-ask-off-next-mac` | `apps/ClientAppleTests/AskReadinessTests.swift` |
| ASK-8 | `client-ask-off-check`, `client-ask-off-plan`, `client-ask-wait`, `client-ask-older-mac` | `apps/ClientAppleTests/AskReadinessTests.swift` |
| ASK-9 | `host-ask-step` | `apps/HostMacTests/HostAskTests.swift` |
| ASK-10 | `ask-wire`, `ask-limits`, `ask-direction` | `Tests/CoreProtocolTests/AskProtocolTests.swift` |
| ASK-10 | `ask-readiness-bytes`, `ask-readiness-direction` | `Tests/CoreProtocolTests/AskReadinessProtocolTests.swift` |
| ASK-11 | `desktop-ask-local`, `desktop-ask-outline`, `desktop-ask-ai`, `desktop-ask-stop`, `desktop-ask-show` | `apps/HostMacTests/DesktopAskTests.swift` |
| ASK-12 | `companion-wire` | `Tests/CoreProtocolTests/AskProtocolTests.swift` |
| ASK-12 | `shortcut-key-label` | `Tests/CoreProtocolTests/KeyLabelProtocolTests.swift` |
| ASK-12 | `companion-shortcut-layout` | `Tests/InputEngineTests/DrawnKeyInputTests.swift` |
| ASK-12 | `client-companion-open`, `client-companion-voice`, `client-companion-block` | `apps/ClientAppleTests/CompanionTests.swift` |
| ASK-12 | `host-companion-install`, `host-companion` | `apps/HostMacTests/CompanionTests.swift` |
| ASK-13 | `ask-words-choose`, `ask-words-never-press`, `ask-examples` | `apps/HostMacTests/DesktopOneFieldTests.swift` |
| ASK-14 | `ask-verbs`, `ask-verbs-guard`, `ask-verbs-plan`, `ask-verbs-menu`, `ask-read-each-time` | `apps/HostMacTests/DesktopOneFieldTests.swift` |
| ASK-15 | `ask-beta-mark` | `apps/HostMacTests/AskAssistantsTests.swift` |
| ASK-15 | `client-ask-beta` | `apps/ClientAppleTests/AskBetaTests.swift` |
| ASK-16 | `assistant-commands`, `assistant-command-quotes`, `assistant-open-code` | `Tests/AgentHookTests/DesktopConnectionTests.swift` |
| ASK-16 | `ask-assistant-steps` | `apps/HostMacTests/AskAssistantsTests.swift` |
| ASK-17 | `assistant-waits-for-connect`, `assistant-wait-ends`, `assistant-wait-first`, `assistant-instructions`, `assistant-tool-hints` | `Tests/AgentHookTests/DesktopConnectionTests.swift` |
| ASK-17 | `assistant-old-connection` | `apps/HostMacTests/DesktopLinkTests.swift` |

## Formal model

`formal/AskTask.tla` has three screens, a block and a phone that can go silent. It has these rules:

- The Mac reads nothing before the check.
- The Mac does only the step that the person saw and approved.
- One task gives one step at most.
- A silent phone ends the task.
