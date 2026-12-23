# Changelog

All notable changes to Blinky are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## Unreleased

### Changed

- Claude Sonnet 5.6 and Claude Opus 5.6 replace the 5.5 versions in Settings, through Claude Code and with an Anthropic API key. Blinky asks Claude Code for these versions by name, because an older Claude Code still takes "sonnet" and "opus" for 5.5. Claude Haiku 5.5 is still the newest Haiku.
- Settings offer four of ElevenLabs' own voices (Eric is the default), which speak Georgian too. The four Georgian voices are gone from the list; one chosen before keeps speaking until you pick another.
- English comes first. A new install follows the Mac's language: it detects the language you speak, or, when the Mac's first language is Georgian, listens for Georgian. Installs set up before keep Georgian. The language button switches from Detect to English. The examples in Settings follow the language: 100 dollars in euros, London for the weather.

### Fixed

- Live typing waits its moment for the last word of a request even when the AI answers quickly: the words count as steady from when the request began, not from an earlier one. The timing tests no longer depend on how busy the machine is (they run on a clock of their own), so CI gives the same result every time.
- Blinky doesn't swear. When he reads messages or pages with swear words, he tells what they say in clean words, in English, Georgian and Russian, aloud and in writing; whatever slips through is replaced with ***. What you dictate to him for someone else stays as you said it.
- Only music, videos and films stop Blinky from listening: players such as Apple Music and Spotify, and sites such as YouTube, YouTube Music and Netflix. Sounds from Facebook, Instagram and other pages don't. In Dia he sees which tab makes the sound, also one in the background.
- Blinky is silent while you type, from the moment the field opens until you talk to him again. His answers stay up to be read.
- Blinky stays in the conversation. He took two parts of the system, Siri's listener and the iOS Simulator's sound service, for music, and stopped listening seconds after each request. Over real music he now waits five seconds for more instead of two and a half.
- "Thank you", "that's it", "never mind" and the like no longer close him, alone or at the end of a request. A goodbye does: "bye", "that's it for now", "stop listening", "ნახვამდის".
- An address typed into the browser is opened. Blinky waits until the address bar is ready, presses Return, checks that the page was taken and tries once more if not. Dia needs that moment, so "facebook.com" sometimes stayed in its address bar.
- Blinky checks his work before a task counts as done. Pages must have opened and windows must be where they belong, which he sees at once; after several steps, or after typing something, the AI gets the screen once more and finishes what is missing.
- ⌘A right after typing a word that macOS corrects selects the text. Before, what Blinky wrote next was added to it instead of replacing it.
- "Open Notes" recognizes a window that is in the Dock in every app.
- Blinky opens things once. "Open Facebook" switches to the tab that has it, in any browser that is running, and "open Paper" brings Paper's window forward instead of asking it for another. A new tab or window is made only when there is none or you ask for one. A search on a site that is open happens in its tab.
- "Open the desktop" ("გახსენი დესკტოპი") opens the Desktop folder at once, in one window. Before, it opened the Finder first and then went to the folder. The same for Downloads, Documents, Pictures and Movies.
- Dia and a few other browsers (Comet, Atlas, Orion, DuckDuckGo) are treated as browsers, so "new tab", "go back" and "reload" run at once there too.
- Choosing Apple or On this Mac under Speech to text also gives Blinky a Mac voice. Before, he went on talking with ElevenLabs. Choosing ElevenLabs again brings its voice back. The Voice page has a clear choice between ElevenLabs and This Mac.
- After a typed request the field has the keyboard again as soon as Blinky answers, finishes or asks something, so the next one needs no click. It stays with your app if you have turned to it meanwhile.
- Songs and videos no longer turn into requests. While another app plays through the speakers, Blinky waits for "Hey Blinky" or the shortcut, turns the sound down while he listens, and listens as before once it is quiet.
- "Hey Blinky" is heard over music, and more reliably without it: what the recognizer reported twice was never matched with its near misses.
- Say “yes” or “no” to Blinky's questions, in Georgian or English. While he listens there are no buttons; if you asked by voice and the microphone was off, it comes on for the answer and goes off again. “Yes, but make it shorter” is a change, not a yes. Typing “yes” works too.
- Blinky always asks before the Delete key removes something other than text, whatever the AI does.
- Blinky no longer says his notes to himself. Sentences the AI writes between its commands are dropped; if it answers with nothing else, it is asked to say it properly.
- Georgian and English stay apart. With the language set to one of them, everything Blinky says and asks is in it, whatever was spoken before; with Detect automatically he follows your last request. Words in the wrong language are sent back to the AI instead of being shown.
- "New tab, please" runs at once like "new tab please".
- The white marks around Blinky have their shadow again, so they can be seen on a light background.
- Saving pictures of the windows and running the tests never open the Keychain.

### Removed

- The command bar, the separate box for typing. Its list of earlier messages, the line with Blinky's current step and the live words while you talk went with it.

- The orange glow around the screen while Blinky works.

### Changed

- Blinky has its own identity on the Mac: bundle id and Keychain service `app.blinky.mac` and the folder `~/Library/Application Support/Blinky`, instead of Glide's `app.glide.mac` and `Glide`. It no longer shares permissions, settings or API keys with a Glide installed on the same Mac. At first launch it copies settings, keys and files from the old names, and never moves or deletes them; macOS asks for its permissions once more.
- CI also runs on every push to `main`.

- The app is called Blinky; it was called Dot, a name OpenAI uses for its own assistant. Say "Hey Blinky" now. The bundle id, the data folder and the saved settings keep their old names inside, so permissions, settings, keys and memory carry over. Delete the old `Dot.app`.
- While the field for typing is open, the keyboard button is a microphone that goes back to talking.
- Settings open from the island too: the gear to the left of the microphone.
- Blinky answers in your tone: casual, polite, dry or playful like your own words, in Georgian with შენ or თქვენ as you say it, and with an opinion when you ask for one. With learning on, he remembers how you talk to him.
- While Blinky works he sits at his laptop with headphones on, from the first step until the task is over. He no longer switches back and forth between thinking and working.
- The menu-bar icon is Blinky's face instead of a pointer. While he works, he is thinking.
- Shorter names in Settings (Talking, Voice, Memory, Widgets, Intelligence, How it works, Permissions), and one short line of explanation instead of several.
- The code, its folders, the docs and the debug key variables (`BLINKY_<PRESET>_API_KEY`) are no longer named Glide. The bundle id stays `app.glide.mac` and the data folder `Glide`, so permissions, settings, keys and memory carry over.
- The app contains its licenses (`Contents/Resources/Licenses`), and requests to OpenRouter no longer carry a link to the Glide repository.
- The first-run window is new. Blinky wakes up in six small steps: hello, a brain, eyes, hands, ears and your first request. He asks for one permission at a time when he needs it, and carries on where he was if macOS restarts him. You can say hello to try the microphone, or choose to type; then the shortcut opens the typing field.
- Settings and the first-run window are neutral white and gray, or near black in dark mode, with round buttons. The color is Blinky's.
- All icons are Blinky's own outline icons, drawn in one style, in the windows, the island and the menu bar.
- Widgets are redrawn with larger, higher-contrast text: a clock with a real face, a battery like Apple's, and a weather card with its own sky.
- When Blinky leaves he waits behind the notch. Rest the pointer on it and he looks out; click and he listens.
- "That's it for now" or "goodbye", in English, Georgian or any other words, closes him and turns the microphone off. He finishes what he is doing first.
- Explanations, drawings, the cursor badge, timers and the app icon are yellow like Blinky; the orange of Glide is gone.
- Blinky's clicks always reach what is under the island, however long it is open.
- You type to Blinky in the island. Type to Blinky… or the keyboard button opens a field below him that grows with your words; Return sends, and his answer comes with a field under it for your reply. He reads along. Drafts are kept, and Escape closes the field.
- When a task fails, the island offers Try Again. The model menu is in Blinky's right-click menu.
- The island is glass, like the iPhone's: black at the notch, fading evenly from the notch's lower edge into clear glass with a bright rim, with what is behind it lightly softened. It stays plain black while it is small, and with Reduce Transparency or Increase Contrast on.
- Blinky's eyes and mouth are black, and the marks around him (question marks, thinking dots, Zs) are white everywhere. Attentive, Curious and Sleepy have the same body as Sad. In the notch he has more room below him.
- Blinky lives in the notch. It grows when you call him, stays as it is while he works, and opens downward for replies, questions and widgets. He is about 40% smaller than before. Displays without a notch get a small one at the top. He can no longer be dragged.
- "Where is…", "how do I…" and "explain this" are answered on the screen itself: the rest dims, the control lights up, and a title and a sentence are written next to it with an arrow, read aloud at your pace. Several things become numbered steps, shown together at the end.
- Labels on circles, boxes and arrows are larger, wrap, and keep clear of each other; notes are black cards.
- Settings is a new window with seven plain pages (Talking, Voice, Memory, Widgets, Intelligence, How it works, Permissions), with Blinky himself in the corner. Every earlier setting is still there; the rarely used ones are folded away.
- The model is told the date and time with every request.
- Blinky no longer talks after doing something. With Speak replies on he speaks when you ask a question, when he needs a choice, a detail or your approval, and when he couldn't do what you asked.
- What you say while Blinky works is added to the job instead of interrupting it. "No…", "wait…" or "stop…" ("არა", "მოიცა", "გაჩერდი") at the start stops him at once, before the sentence is over, and the rest says what to do instead; "stop" alone ends the job. Typing still interrupts.

### Added

- `TRADEMARKS.md` (linked from the README) says that the Blinky name, character and icon are Hidden Design's and not covered by the MIT License.
- `THIRD_PARTY_NOTICES.md` lists the third-party code, models and data Blinky uses, with their licenses.

- Windows without a click: "maximize the window", "minimize it", "make it full screen", "put it on the left", "center the window" and the same in Georgian ("გაშალე ფანჯარა", "ჩაკეცე", "გადაიტანე მარცხნივ") run at once, without the AI. So do "show the desktop", "show all windows" and "take a screenshot". In longer requests he can arrange several, such as Safari on the left and Notes on the right.
- He knows more shortcuts of macOS, the Finder, browsers and text, and uses them before he clicks.
- A shortcut for typing: ⌃⇧Space opens the field from any app and puts it away again. Settings > Talking has others, or ask Blinky to change it.
- "Play", "pause the music", "next song", "previous song", "turn it up" and the like, in English and Georgian, run at once for whatever is playing, in any app or browser tab. Blinky's AI presses the same media keys (`key playpause`, `nexttrack`, `previoustrack`, `volumeup`…) instead of looking for buttons, and is told when something plays or is paused, so it doesn't pause what it has just started or open a website to go on.
- Think ahead: Blinky asks the AI as soon as you go quiet, and acts the moment your sentence is over. If you go on, he starts over. It can be turned off in Settings or by asking him.
- Simple commands work in Georgian too ("ჩამოსქროლე", "ახალი ტაბი", "დააკოპირე"), and scrolling, zooming, opening a new tab and switching tabs start while you are still talking.
- Blinky gets to know you: your name, people, work, apps, how you like things, how you write and what is going on. He learns quietly from what you say to him, uses it once he is sure, and shows all of it in Settings > Memory, where you can correct, delete or turn it off. "Remember that…", "forget that…" and "what do you know about me?" work too. Kept in a file on this Mac.
- Blinky remembers the conversation and unfinished tasks. Before, a long task, 15 quiet minutes or a new model made him start from nothing, so "continue" after entering a PIN meant nothing to him. Kept in memory only, for up to a day.
- Blinky knows his own settings and changes them when you ask: voice, speed, AI model, language, pause, shortcut and more. A card shows the change, with Undo. He asks before changes that send something to another company, keep the microphone on, let him work longer or are remembered for good. Keys, server addresses, permissions and his safety questions stay yours.
- Widgets: the time, date, weather, calendar, reminders, timers, battery, exchange rates and sums appear as cards in the island, without a browser. Plain questions in English and Georgian are answered at once, without the model. Reminders can be checked off, timers canceled, and added reminders and events undone on the card. New commands for the model: `show`, `timer`, `remind`, `checkoff` and `event`.
- Blinky works while you are still talking. When the live words show that you have gone on to a next step, the model gets the words so far and does only the steps that are complete; it gets the rest as you say it, and the whole sentence at the end. Dictated text and lists count as one step. Nothing that needs your approval is asked or done before the request is finished. Taking something back mid-sentence ("no, wait, the other one") stops him until you have finished. Settings > Voice > Start on steps while I'm still talking, on to begin with.
- Apps open while you are still talking. "Open Figma and copy the image there" (or "გახსენი ფიგმა და…") opens Figma about a third of a second after its name is heard; the rest waits until you finish, and the model is told what is open already. It covers the apps on your Mac and fourteen well-known sites (in a new tab), by their English or Georgian names, only at the start of a request and only while Blinky isn't working on something. A request that only opens something no longer needs the model in Georgian either. Settings > Voice > Open apps while I'm still talking, on to begin with.
- "Hey Blinky" wakes him without the shortcut (Settings > Voice, off until turned on, macOS 26 or later). The phrase is recognized on the Mac by Apple's dictation model, which only runs while the microphone hears something like a voice; nothing is sent or kept. It rests while Blinky listens or talks, and while the screen is asleep or locked. With a Bluetooth headset as the microphone, the Mac's own is used, so the headset keeps its sound quality.
- How fast Blinky talks: Settings > Voice > Speed, 0.8 to 1.8 times the voice's own pace, 1.25 to start with. The pitch stays the same.
- Blinky's safety questions and the sentences he writes himself are in Georgian when he is spoken to in Georgian, and the model is reminded of the language with every message. Before, questions such as "Send the message to Sam?" were often in English.
- Shorter spoken replies: a few words after doing something, one sentence for an answer.
- Blinky talks. With Speak replies on, his replies and questions are spoken by ElevenLabs (`eleven_v4_turbo`, Georgian included) as the sound arrives, his mouth moves with it, and the model is asked to end each task with a spoken sentence. Settings > Voice offers four Georgian voices, the voices in your ElevenLabs account and the Mac's voice, with a button to hear him. The microphone ignores him while he talks; the shortcut or a click interrupts him. If ElevenLabs can't speak, his reply says why and the Mac's voice takes over.
- Blinky's eyes follow the mouse pointer, whether you or he is moving it.
- Voice mode with Blinky, the Hidden Design character. The shortcut brings him out and starts listening, with no transcript on screen: his fourteen expressions show whether he hears you, thinks, works, asks, is done or ran into a problem. Replies and confirmations appear in a bubble above him. He can be dragged, has a small row of controls on hover and a menu on right-click, and leaves (turning the microphone off) after 45 seconds of silence.
- `--pet-snapshot <prefix>` (debug builds) renders his expressions and messages to PNGs.
- Renamed to Blinky: the app, its windows, menus and messages, and the name the model knows itself by. The bundle id stays `app.glide.mac`, so permissions, settings and saved keys carry over.
- Voice in Georgian and other languages Apple doesn't recognize: Settings > Voice accuracy > ElevenLabs Scribe v3 streams your speech to ElevenLabs Scribe v3 Live, in the language you pick: Georgian (the default), English, or Detect automatically. A KA/EN button next to the microphone switches between Georgian and English with one click, also while listening (the words heard so far in the old language are dropped). Live words come from its partial transcripts and the text sent from its final one (the live words if that takes over 2.5 s). Audio is sent only while the microphone hears voice, with half a second of lead-in. Needs an ElevenLabs API key, kept in the Keychain.
- Change lists: in the same window, a screen lists only the elements that changed since the last full list the model saw (`changed:`, `added:`, `removed: #ids`), instead of every element again. Element ids now stay the same from look to look while an element stays on screen. The full list still goes out for a new task or instruction, another window, after a failed or refused step, every 8 screens, when the change list would be more than 60% of the full list, and whenever the model might no longer see the earlier full list.
- Screenshots of a task in one window show only that window, at the same scale: the canvas becomes the front window (0,0 at its top-left corner), so clicks by coordinate still land exactly. A screen with a menu or popover over the window's edge keeps the whole display, and so does a screenshot the model asks for (`look screenshot`), which may need the Dock or a menu bar extra. Turn it off with `defaults write app.glide.mac cropScreenshotsToWindow -bool NO`.
- `--bench … --frames` measures both on a canned multi-step task (no real screen): message and screenshot sizes, and per-step latency and prompt tokens for each model.
- More accurate voice input. When a pause sends your words, Blinky transcribes that audio again with Cohere Transcribe 2.0 Nano (Apache-2.0) on your Mac's Neural Engine, through [FluidAudio](https://github.com/FluidInference/FluidAudio), in its clean mode, which drops fillers and repeats. On the bundled test set (40 synthetic voice commands, Indian, US and UK English voices) its word error rate was 0% against 2% for Apple's recognizer, and 1.2% against 10.3% with noise added, at about 0.2 s per command on an M5. Apple's text is still sent when the model isn't ready, takes longer than 0.8 s, returns something implausible (repeated words or phrases, far too many or too few words), the utterance is longer than 35 s, or the language isn't one of the model's 14. Nothing leaves your Mac: the model is a one-time download of about 600 MB from Hugging Face to `~/Library/Application Support/Glide/Models`, and audio is only kept in memory (the last 35 s, while the microphone is on).
- Settings > Voice accuracy: Best (Cohere Transcribe on your Mac, the default) or Apple only, with the model's state ("Downloading voice model… 42%", "Preparing…", "Ready", or an error with Retry). People who use voice get the model downloaded, compiled for the Neural Engine and warmed up in the background at launch; otherwise it happens the first time they talk. Listening never waits for it.
- `--transcribe-bench <dir>` (debug builds): word error rate and per-clip time of Apple SpeechAnalyzer, Cohere Transcribe 2.0 Nano and, for comparison, Parakeet TDT v3 on recorded clips with reference transcripts, and with `--live` the app's own live path played in real time. It never uses the microphone.
- OpenCode provider: free models such as DeepSeek V4.1 Flash with no API key, through a local `opencode serve` process with an isolated agent: its one tool, `read`, must ask, and Blinky rejects every request (OpenCode's free models refuse requests that offer no tools). Signed-in OpenCode providers (`github-copilot/<model>`) work too.
- Commands written as DeepSeek tool-call markup are read and run.
- Instant commands: "open Safari", "go to github.com", "new tab", "scroll down" and similar requests run without a model call (Settings > Run simple requests instantly).
- App notes: tips for common apps in what the model sees, plus your own in `AppNotes.json`.
- Progress checks: the model is told when its commands changed nothing, and a task that repeats the same commands without effect stops.
- Settings has a Done button, and Escape closes it.
- A redesigned command bar. At rest it is a small "Ask Blinky" capsule at the top of the screen with a microphone button; it grows downward for typing, voice, work in progress, steering, confirmations, errors and the conversation. It follows the system's light or dark appearance and respects Reduce Motion.
- The bar can be dragged to the left, center or right of the top of the screen, and remembers where it was put.
- A red Stop button and the elapsed time while a task runs. The first Escape in the bar shows "Esc again to stop".
- A Stop Task item in the menu-bar menu, and a menu-bar icon that changes to a pointer with motion lines while a task runs.
- ⌘D in the command bar switches between voice and typing, keeping what was typed.
- A waveform of the microphone level while you talk, and spoken words shown dimmed until the task picks them up.
- Resting the pointer on the bar shows an X that minimizes it; a running task keeps going. A minimized bar comes back by itself only for a confirmation, an error that ended the task, or the final reply.
- Confirmations appear as a card with Cancel and Continue. Typing in the field below the card declines it and sends your words as a new instruction.
- Resting the pointer on a drawing shows an X that removes it. The agent's own clicks never do.
- The done check: a `done` after a click, Return or app launch is accepted only when the screen shows a change within about 1.5 seconds (and the opened app is in front). Screens with too few accessible elements to compare are not checked. The model is told once; a second refusal ends the task with "I'm not certain the last step worked."
- Sheets, dialogs, popovers and menus are recognized as layers: their controls are listed first and tagged `(in sheet)` and the like, and the screen shows the sheet's or dialog's text.
- Right before Return or Space, Blinky checks what the key would press in the live app and asks first if that is a Send or Delete-style button.
- Retries for transient provider failures (dropped connections, HTTP 500, 502, 503, 504 and 529, overload errors, cut-off streams, and 429 when the provider asks for a wait of 3 seconds or less): up to two within 6 seconds, only before any text has arrived.
- "page up", "page down", and "again" or "more" after an instant scroll, as instant commands.
- `--panel-snapshot` renders every command bar state in light and dark appearance. A new `BlinkyUITests` test target covers the bar's logic.

### Changed

- The screenshot's long edge is capped at the screenshot width, so a portrait display no longer gets a picture taller than wide.
- Live words come from Apple's SpeechAnalyzer and SpeechTranscriber on macOS 26 and later: on device, with no one-minute limit per recognition task, and a fresh analyzer for each utterance. Blinky downloads the language's model through the system if it is missing (and uses the older recognizer until it is there). `SFSpeechRecognizer` is still used on macOS 14 and 15, when SpeechAnalyzer doesn't support the language, and if it fails mid-session.
- Building Blinky needs Swift 6.0 (Xcode 16) or later, for FluidAudio; Swift 6.2 (Xcode 26) or later for the SpeechAnalyzer engine.
- Renamed Freefall to Glide. The app is now `Glide.app` with bundle id `app.glide.mac`, the Swift targets are `Glide` and `GlideCore`, the repository is `kendrekaran/glide`, and the debug key variables are `GLIDE_<PRESET>_API_KEY`. macOS treats it as a new app, so Screen Recording, Accessibility, Microphone and Speech Recognition have to be granted again (and the old Freefall entries can be removed in System Settings). At first launch Glide copies your settings (from `app.freefall.mac`), your API keys (from the Keychain service `app.freefall.mac` to `app.glide.mac`, which may ask once for Keychain access) and `~/Library/Application Support/Freefall` (moved to `Glide`; if a `Glide` folder already exists, only the files it lacks are moved). Nothing already set under the new name is overwritten, and the old settings and Keychain items are left in place.
- The risk gate also asks before OK or Yes in a warning dialog, Return or Space on a focused Send or Delete button, dragging onto the Trash, and typing destructive shell commands.
- Before a click, the target is checked again: a changed role, a label that became risky, or a covering window or dialog cancels the click.
- A failed command drops the rest of its batch, including lines still streaming, and the next screen lists what was skipped. A `done` in that turn is refused, and a task stops after three failing turns in a row that make no progress.
- Element ids that weren't on screen, `type` and `set` lines with an unclosed quote, and invalid lines after commands are refused before they run. Lines after `done` or `look` are ignored.
- A model-written `confirm` waives the risk gate's question only when it repeats the risky step's words, and covers a password-field prompt only when it mentions a password.
- In a sheet or dialog, the risk gate judges a button against that dialog's text instead of the whole screen.
- Clicks and `set` on a control that reads disabled are refused, after a short wait in case it is being enabled.
- Instant shortcuts depend on the app in front: "reload", "go back" and "go forward" run instantly only in browsers, tab shortcuts only in browsers, Finder and the terminals. In other apps those requests go to the model, so ⌘R is no longer pressed in Mail (Reply) or ⌘T in Mail (the Fonts panel).
- After a batch, the screen is looked at again while it still matches the old one (up to 1 s, 1.5 s after opening an app), so slow apps are not reported as unchanged. Fast apps cost nothing extra.
- Sparse screens are read in one pass together with their screenshot instead of two.
- A rejected `reasoning_effort` steps from none to minimal to low before the field is dropped, and the level is remembered across launches. Gemini 4 and Gemini 3 Flash models, which only work with thinking on, start at the lowest level they accept.
- Starting voice input also warms the provider connection.
- The model prompt: use only listed ids, a disabled control may be clicked right after the command that enables it, commands stay in English while typed text follows your language, and `wait` after `open` is rarely needed.
- Steers show in the command bar's conversation. Try Again repeats the original instruction without them.
- A confirmation is approved only by a click, or by Return on an empty field after the bar was focused and the card has been up for 0.4 seconds. The shortcut focuses the bar instead of hiding it while a confirmation waits.
- The finished state stays for a reading time based on the reply (8 to 30 seconds) and pauses while the bar is hovered or focused.

### Fixed

- Explanations light up exactly what they are about. Blinky is now told where the parts of a window are (sidebars, lists, toolbars, panels), so he no longer guesses their place or lights one row for a whole list; a rough rectangle moves to the part it nearly covers, several controls can be lit as one group, and a long document is lit only where it can be seen.
- Turning the microphone off right after speaking could leave Blinky deaf: that sentence was never sent, nor any after it, until he was restarted (with ElevenLabs voice input).
- The command bar cut its conversation, error messages included, down to a one-pixel sliver. Errors now show in full, with Try Again and Settings… buttons.
- Invisible characters (zero-width spaces, direction marks) in on-screen labels could hide a Send or Delete button from the risk gate. They are now removed.
- An approved `confirm` with unrelated text could cover a risky click that followed it (for example a `confirm "Open settings?"` before a click on "Delete account").
- After `open` gave up waiting for a slow app, the next `type` or `key` could land in the previous app. Keys now wait up to 500 ms for the opened app and are refused if another app is still in front. They are also refused while an unseen Gatekeeper or notification alert is in front.
- `set` could press ⌘A and type into a whole document or page when its click missed the field. It now refuses targets that can't take text and checks the focus before selecting.
- Opening a URL in the current tab could type it into a web page's field. It is now typed only when the address bar has the focus, and opens a new tab otherwise.
- The default Gemini preset paid for a rejected request on its first turn.

## 0.1.0 - 2026-12-15

First public release.

### Added

- Menu-bar app with a command bar (⌃⌥Space by default) for typed and spoken instructions.
- Real-time agent loop: observe the frontmost app, send it to the model, and run each command the moment its line arrives while the reply is still streaming.
- Line-based action language: `click`, `move`, `drag`, `scroll`, `type`, `set`, `key`, `open`, `wait`, `look`, `say`, `confirm`, `done`, and on-screen drawings (`circle`, `arrow`, `box`, `highlight`, `note`, `draw`, `clear`).
- Steering mid-task, double-Escape stop, and automatic pause when you use the mouse or keyboard.
- "Show me" answers with drawings on screen instead of clicks.
- Perception from the accessibility tree, with screenshots from a warm ScreenCaptureKit stream when the element list isn't enough.
- Voice input that sends at each short pause, and optional spoken replies.
- Model backends:
  - Claude Code CLI, using your Claude subscription, with a warm process and a standby.
  - Anthropic Messages API format: MiniMax, DeepSeek, Kimi (Moonshot), OpenRouter, Anthropic API and any other Anthropic-compatible endpoint.
  - OpenAI Chat Completions format: OpenAI, Google Gemini, Groq, LM Studio and any other OpenAI-compatible endpoint.
  - Ollama's native API for local models.
- Settings for the AI provider: API key, model, base URL, Refresh models and Test connection.
- Model menu in the command bar listing Claude Code models and configured API models.
- API keys stored in the macOS Keychain, never logged.
- Thinking turned off where providers allow it, with an automatic fallback for models that reject the setting.
- Safety layers: model-written `confirm`, a model-independent risk gate for send, buy and delete actions, approval for password fields and guarded shortcuts, password fields never read, and on-screen text treated as data.
- Debug modes: `--bench`, `--dry-run`, `--run-task` (one real task with confirmations declined and a 120 s timeout), `--list-models`, `--dump-screen`, `--panel-snapshot` and `--version`, with `--model <id>` and `--base-url <url>` options and `BLINKY_<PRESET>_API_KEY` key overrides.
- Unit tests for the core logic, with a stub HTTP server and a fake Claude Code CLI, so tests need no network or keys.
- Build and signing scripts, CI, and project documentation.
