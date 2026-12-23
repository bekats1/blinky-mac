# Blinky

Blinky is an open-source macOS menu-bar app that lets an AI model operate your Mac in real time. You tell it what you want, by typing or by talking, and it clicks, types and scrolls for you while you watch. You can change your mind halfway through, grab the mouse to pause it, or ask it to point something out on screen instead of doing it.

You choose the model. Blinky works with your Claude subscription through the local Claude Code CLI, with OpenCode's free models (no key at all), with an API key from DeepSeek, Kimi (Moonshot), MiniMax, OpenRouter, Anthropic, OpenAI, Google Gemini or Groq, with any Anthropic- or OpenAI-compatible endpoint, or fully offline with Ollama or LM Studio.

There is no Blinky server and no Blinky account. Your instructions and what Blinky reads from the screen go straight from your Mac to the provider you picked, or nowhere at all if you run a local model.

Blinky is built on [Glide](https://github.com/kendrekaran/glide) by the Glide contributors (MIT, see [LICENSE](LICENSE)), which was inspired by OpenAI's Skydive. What's new here is Blinky himself, the Hidden Design character, who listens and talks back in voice mode, in English, Georgian and many other languages. It is not affiliated with OpenAI, Anthropic or any model provider.

- [Using it](#using-it)
- [Quick start](#quick-start)
- [Choose your AI](#choose-your-ai)
- [Latency](#latency)
- [The action language](#the-action-language)
- [Settings](#settings)
- [Privacy](#privacy)
- [Security model](#security-model)
- [Troubleshooting](#troubleshooting)
- [Project layout](#project-layout)
- [Development](#development)
- [Contributing](#contributing)
- [License](#license)

## Using it

1. Press **⌃⌥Space** (Control-Option-Space). Blinky appears and listens. The shortcut can be changed in Settings.
2. Say what you want. Your words are not shown; Blinky turns blue while he hears you.
   - "Open a new Safari tab and go to apple.com"
   - "Reply to Sam's last message in Messages saying I'll be ten minutes late"
   - "Turn on Do Not Disturb"
3. Blinky starts acting as soon as the first command arrives, and a yellow cursor badge follows the pointer he moves.
4. He answers questions, out loud if **Blinky talks** is on. What he does, he does silently. Swear words in what he reads he leaves out.

Press the shortcut while he talks to interrupt him, and otherwise to stop listening. Say "goodbye", "that's it for now" or "stop listening" (or "ნახვამდის", "მადლობა, სულ ეს არის") and he leaves; if he is still working, he finishes first. "Thank you" alone doesn't end the talk. Blinky also leaves, and the microphone goes off, after 45 seconds without a word.

He starts before you finish: "Open Figma and copy the logo…" opens Figma while you are still talking, and "გახსენი ფიგმა და…" does too. He does each further step once you go on to the next one, so by the time you stop talking much of it is done. Anything that sends, deletes or buys waits until you have finished, and he still asks first. Both can be turned off in Settings > Talking.

He opens things once. If a site is open in a tab or an app has a window, he switches to it; say "in a new tab" or "a new window" when you want another. He finds tabs by their titles, so one whose title doesn't name its site may be missed.

Windows need no click: "maximize the window", "put it on the left" or "ჩაკეცე ფანჯარა" use macOS's own window commands, at once and without the AI. Before a task counts as done he checks it: that the page opened, that the window moved, and after several steps the AI looks at the screen once more.

While he works, what you say next is added to the job instead of interrupting it. To change course, start with "no", "wait" or "stop" ("არა", "მოიცა", "გაჩერდი"): he stops at once and listens to the rest. "Stop" alone ends the job.

To call him without touching the keyboard, turn on **Say “Hey Blinky”** in Settings > Talking (macOS 26 or later). Say "Hey Blinky", wait until he appears, then talk. The microphone stays on for this, so macOS shows its orange dot; your Mac recognizes the phrase by itself and sends nothing until he wakes.

**Music and videos.** While a player (Apple Music, Spotify, VLC…) or a site for music, videos or films (YouTube, YouTube Music, Netflix, Twitch…) plays through the speakers, Blinky doesn't take in what he hears, so a song's words never become requests. Say "Hey Blinky" (macOS 26 or later) or press the shortcut: he turns the sound down, listens to one request and turns it back up. He listens as before once it is quiet. With headphones nothing changes. "Play", "pause the music", "next song", "turn it up", "გააჩერე მუსიკა" or "შემდეგი სიმღერა" work at once, without AI or opening a website, for whatever is playing or paused. Sounds from other websites and apps, such as Facebook or Instagram, don't stop him: he looks at which tab makes the sound. The list is in `Sources/BlinkyCore/Entertainment.swift`.

### Widgets

Everyday things don't need a browser. Ask, and the answer appears as a card in Blinky's bubble, with a short sentence:

| Ask about | For example | Where it comes from |
| --- | --- | --- |
| Time and date | "What time is it in Tokyo?", "რომელი საათია?" | Your Mac |
| Weather | "What's the weather?", "Will it rain this week?", "ხვალ რა ამინდი იქნება?" | [Open-Meteo](https://open-meteo.com) |
| Calendar | "What do I have today?", "Put lunch with Ana in my calendar on Sunday at 1" | Apple Calendar, with every account you added to it |
| Reminders | "Remind me to call the bank tomorrow at 5", "მაჩვენე შეხსენებები" | Apple Reminders |
| Timers | "10 minutes for the tea", "How much time is left?" | Blinky (they go on if you restart him, and ring with a sound) |
| Money | "100 დოლარი რამდენი ლარია?" | [ExchangeRate-API](https://www.exchangerate-api.com), updated daily |
| Battery, sums and conversions | "How much battery is left?", "What's 18 percent of 245?" | Your Mac, the AI model |

The cards are live: check a reminder off, cancel a timer, or press **Undo** on what Blinky has just added. The plainest questions ("What's the weather?", "რა ამინდია?") are answered at once, without the AI model. For the weather Blinky uses your Mac's location, or the city you enter in Settings > Widgets.

### He remembers

Blinky remembers your last 12 requests for up to a day: what you asked, what he did and said, and whether it got finished. If Messenger wants your PIN, enter it and say "continue" ("გააგრძელე"): he goes on from that step, even if you asked for something else in between or changed the model. "Tell Giorgi the same" and "what did I ask you before?" work too.

This memory is never written to disk: it is gone when Blinky quits, when you choose New Conversation, and when you switch to another company's model.

### He gets to know you

Over time Blinky learns who you are: your name, your people, your work, what you use, how you like things, how you write, and what is going on in your life. Then "write to my brother" just works, and messages sound like you.

- **How he learns.** A minute or two after your last request, a quiet second look at what you said (at most every 10 minutes) notes what will still matter in a month. Something heard once or unclear stays under *Not sure yet* and isn't used until it comes up again. Newer facts replace old ones; trips and deadlines go when they are over.
- **From what.** Only from your own words to him, plus your name from your Mac account and which apps you spend time in (names and minutes). Never from text on your screen, so a web page can't plant a "fact" about you.
- **Never kept.** Passwords, PINs, codes, card and account numbers. He is told to leave out health, beliefs, money and other people's private matters unless you ask him to remember them.
- **Tell him.** "Remember that my sister is Elene", "forget that…", "forget everything", "what do you know about me?", "stop learning about me".
- **See it all** in Settings > Memory: correct it, delete it, add to it, or turn learning off.

### He can change himself

Blinky knows how he is set up, and you can ask him to change it: "change your voice to a man's", "use the smartest model", "talk slower", "don't cut me off", "stop listening for Hey Blinky", in Georgian too. A card shows what changed, with Undo. A new model or thinking level is used from your next request.

| | |
| --- | --- |
| **Changes it at once** | His voice, speed and whether he talks; the Claude model and how much it thinks; your language and pause; the shortcut; mouse speed; drawings; early starts; weather city and units; anything that sends less or lets him do less. |
| **Asks you first** | Moving to another company's AI model, letting ElevenLabs hear you or speak for him when it didn't before, turning on "Hey Blinky", more steps per task, a screenshot at every step, turning learning about you back on, forgetting everything, and remembering something that isn't in your own words. The app asks, whatever the model thinks. |
| **Only you** | API keys, server addresses, permissions, pausing when you use the mouse, and his approval questions. He has no command for these; he tells you so and opens the right page of Settings. |

### His face

His eyes follow your mouse pointer, and his mouth moves with his voice.

| He looks | It means |
|---|---|
| Yellow, round | Listening |
| Blue, leaning in | He hears you |
| Purple cloud | Thinking |
| Headphones on, at his laptop | Working |
| Blue with a question mark | Asking before a step that is hard to undo |
| Yellow and spiky, wide-eyed | Paused, because you are using the Mac |
| Yellow with a mouth | Telling you something |
| Happy flower, or a pink star after a long task | Done |
| Blue drop, or wobbly purple | A problem with the task, or with voice input |
| Flat and beige | About to leave |

He lives in the notch. When you call him it grows and he looks out; while he works he stays where he is and his face shows it. Replies, questions and [widgets](#widgets) open underneath. When he leaves he waits behind the notch: rest the pointer on it and he looks out, click and he listens. While he is out, rest the pointer on him for Settings, the microphone, KA/EN, typing and Stop (or hide); right-click for everything else. On a display without a notch he gets a small one of his own at the top. He never takes the keyboard from the app you are in, and clicks next to him go to whatever is behind.

**Typing.** The island has a text field too. Open it with ⌃⇧Space, the keyboard button beside Blinky, or **Type to Blinky…** in his menu and the menu-bar menu. While you type he answers in writing only, without a sound. The keyboard button becomes a microphone that takes you back to talking.

While it works:

- **Steer.** Type or say a new instruction at any time. It goes to the model right away, the model follows the newest instruction, and Blinky changes course.
- **Stop.** Press Escape twice, rest the pointer on Blinky and click Stop, or choose Stop Task from the menu-bar icon.
- **Take over.** Move the mouse, click or type in another app and Blinky pauses. Leave the mouse alone for a moment and it carries on. (You can turn this off in Settings.)
- **Confirm.** Before anything that is hard to undo or that other people will see, such as sending a message, posting, submitting a form, buying something or deleting files, Blinky stops and asks you to approve the exact step. Just say “yes” or “no” (“კი”, “არა”).
- **Ask "where is…", "how do I…" or "explain this".** The screen dims, the right control lights up, and Blinky writes on the screen what it is and what to do, with an arrow to it, while he reads it aloud. Longer answers are numbered steps: the light moves on when he has finished a sentence, and at the end you see them all together. If the answer is behind another page he shows you the way, opens it and goes on there. You can move the mouse meanwhile; a click or a scroll ends the explanation, as does pressing Escape twice. It fades by itself after a while.
- **Ask for a drawing.** "Circle the Send button" gets a circle, an arrow, a box or a note. Rest the pointer on a drawing and an X appears to remove it.

When you talk, every short pause sends what you have said so far. Blinky can start on "open Mail" while you are still saying "and write to Sam".

Live words come from Apple's speech recognition (they are never shown). When a pause sends them, Blinky transcribes that stretch of audio again with Cohere Transcribe 2.0 Nano, an open speech model that runs on your Mac's Neural Engine and is more accurate, especially with accents, background noise and names. It also leaves out "um"s and repeated words. That takes about 0.2 seconds on an M5. If the model isn't ready yet, takes longer than 0.8 seconds or returns something that looks wrong, Blinky sends Apple's text instead. The model is a one-time download of about 600 MB; until it is ready, Apple's text is used. Choosing Apple under Settings > Talking turns it off.

To talk in a language Apple doesn't recognize, such as Georgian, or to mix languages, choose ElevenLabs under Settings > Talking and add an ElevenLabs API key. It detects the language you speak by default; to pin one, use the language button next to the microphone (one click switches between English and Georgian, even mid-sentence) or Settings. It runs in the cloud: while the microphone hears you, that audio goes to ElevenLabs and is billed to your ElevenLabs account.

### Languages

Blinky is in English first, and fully at home in Georgian, which was the language he was made in.

- **What starts in which language.** A new install follows your Mac: with Georgian as the Mac's first language he listens for Georgian; otherwise he detects the language you speak. Everything can be changed in Settings. If you used Blinky before English became the default, your setup stays Georgian.
- **Talking and answers.** The AI answers in the language you used. Speech to text covers 14 languages on your Mac, Apple's languages with Apple, and 90+ with ElevenLabs; his ElevenLabs voice speaks them too.
- **English and Georgian only, for now.** The things Blinky does without asking the AI understand English and Georgian: instant commands ("open Safari", "scroll down"), widgets ("what's the weather?"), yes and no to his questions, goodbyes and settings changes. In other languages those requests go to the AI, which is slower but works. Settings and the rest of the app are in English.

Adding a language is welcome; [CONTRIBUTING.md](CONTRIBUTING.md#adding-a-language) says where the words live.

### His voice

With **Blinky talks** on, Blinky answers your questions aloud. He does what you ask for silently, and only speaks up when he needs something from you, wants your approval, or couldn't do it. He speaks through ElevenLabs (the `eleven_v4_turbo` model, which speaks Georgian and 90+ other languages), with the voice you pick under Settings > **Voice**: four of ElevenLabs' own voices (Eric is the default), any voice in your own ElevenLabs account, or the Mac's built-in voice. **Hear him** plays a sample.

He uses the same ElevenLabs key as voice input. The key needs **Text to Speech** access, and Voices read access if you want your own voices in the list. If ElevenLabs can't speak, the reason appears in small print under his reply and the Mac's voice takes over (macOS has none for Georgian, so then he stays quiet).

The microphone ignores everything while he talks, so he never takes his own words for yours. Press the shortcut or click him to interrupt.

**Model** in Blinky's right-click menu switches models between tasks, so you can keep a fast model as the default and move to a stronger one for a hard task.

### Typing in the island

The field is always at the bottom of the island, under Blinky and whatever he says, and grows with what you write, up to five lines. The app you were in stays in front the whole time, and the microphone is off while you type.

- **Sending.** Press Return or click the arrow. The keyboard goes back to your app at once, because that is where Blinky works next. His answer comes with a field under it: click it to reply.
- **Steering.** Open the field while he works and add something; it goes into the running task.
- **Questions.** Blinky never takes the keyboard to ask, so a Return you meant for another app can't approve anything. While he listens, say “yes” or “no”; “yes, but make it shorter” changes the request instead. If you asked by voice and the microphone was off, it comes on for the answer only. With the microphone off, click Continue, type “yes”, or click the field and press Return while it is empty (a Return in the first 0.4 seconds is ignored). Typing something else declines and sends your words instead. Escape declines.
- **Errors.** When a task fails, **Try Again** repeats your original request.
- **One after another.** When Blinky has answered, finished or asks you something, the field is ready for your next words without a click. If you clicked or typed in another app meanwhile, or he waits for you to enter a password, the keyboard stays there. Escape puts the field away.
- **Drafts.** What you have typed stays when you switch to talking or click elsewhere, and is there the next time you open the field.

### Keyboard shortcuts

| Keys | Where | What it does |
| --- | --- | --- |
| ⌃⌥Space (configurable) | Anywhere | Bring Blinky out and listen; press again to stop. |
| ⌃⇧Space (configurable) | Anywhere | Open the field to type; press again to put it away. |
| Return | While typing | Send. When Blinky is asking something and the field is empty, approve. |
| ⌥Return | While typing | Start a new line. |
| Escape, Escape | Anywhere, while a task runs | Stop the task. The second press must follow within a second. |
| Escape | While typing | Decline a question; otherwise clear the field, then put it away. |
| ⌘D | While typing | Switch to talking. What you have typed is kept. |

## Quick start

### Requirements

- macOS 14 Sonoma or later, on Apple Silicon or Intel.
- Xcode 16 or later (Swift 6.0 or newer), or its command line tools (`xcode-select --install`), to build. Build with Xcode 26 (Swift 6.2) or later to get the SpeechAnalyzer live voice engine on macOS 26; older toolchains build Blinky with Apple's older recognizer only.
- One of: the Claude Code CLI signed in to your Claude account, an API key from a supported provider, or Ollama or LM Studio running locally.

### Build and open

```sh
git clone https://github.com/bekats1/blinky-mac.git
cd blinky-mac
scripts/build_app.sh            # builds and signs build/Blinky.app
open build/Blinky.app
```

Other options:

```sh
scripts/run.sh                  # build, quit any running Blinky, then open the new build
scripts/build_app.sh --install  # also copy the app to ~/Applications
```

The build script signs the app with the identity in `CODESIGN_IDENTITY` if you set it, otherwise with the first valid "Apple Development" or "Developer ID Application" certificate in your keychain. If it finds neither, it signs ad hoc and prints a warning: macOS ties privacy permissions to the code signature, so an ad hoc build asks for its permissions again after every rebuild. A free Apple Development certificate (Xcode > Settings > Accounts) avoids that.

Blinky has no Dock icon. It lives in the menu bar; use the shortcut or the menu-bar icon to open it.

### Grant permissions

The first launch opens a short setup window. macOS asks for each permission the first time Blinky needs it, and you can review them later in System Settings > Privacy & Security.

| Permission | Required | Why |
| --- | --- | --- |
| Accessibility | Yes | Read the controls of the frontmost app (buttons, fields, menus), move the pointer, click and type. Also needed to notice your key presses in other apps (double Escape, pause on typing). |
| Screen Recording | Yes | Take a screenshot when the controls alone are not enough, for example in games, canvases or apps with poor accessibility support. |
| Microphone | Only for voice | Hear your instructions while the microphone is on, and "Hey Blinky" if you turn that on. |
| Speech Recognition | Only for voice | Turn your speech into text. macOS does this on your Mac when the language model for your language is installed. Blinky's own voice model (see [Settings](#settings)) also runs on your Mac. |
| Calendar, Reminders | No | Show what's on and add events and reminders you ask for. Asked for the first time you do. |
| Location | No | The weather where you are. Not needed if you enter a city in Settings > Widgets. |

### Pick a provider

Open Settings from the menu-bar icon. Under **AI provider**, pick one, paste its API key if it needs one, choose a model, and click **Test connection**. Keys are saved in the macOS Keychain. The next section explains the choices.

## Choose your AI

| Provider | How to get access | Default model | Notes |
| --- | --- | --- | --- |
| Claude Code | Install Claude Code, run `claude` in Terminal once and sign in | Claude Haiku 5.5 | Uses your Claude Pro or Max subscription through the local CLI. No API key in Blinky. |
| OpenCode (free models) | Install [OpenCode](https://opencode.ai/download) | `deepseek-v4.1-flash-free` | No key. Blinky runs `opencode serve` on this Mac and uses OpenCode's free models, which are rate-limited. Models you've signed in to with `opencode auth login` (for example `github-copilot/<model>`) work too. Steps take about 0.7 to 2 s once warm. |
| MiniMax | [platform.minimax.io](https://platform.minimax.io) | `DeepSeek-Flash` | DeepSeek Flash on MiniMax is the fastest setup we have measured: about 0.8 to 1.3 s from instruction to first action. |
| DeepSeek | [platform.deepseek.com/api_keys](https://platform.deepseek.com/api_keys) | `deepseek-flash` | Direct from DeepSeek. DeepSeek models are text only: they work from the element list, without screenshots. |
| Kimi (Moonshot) | [platform.moonshot.ai/console/api-keys](https://platform.moonshot.ai/console/api-keys) | `kimi-k2.7-code-highspeed` | Mainland China keys: use "Other Anthropic-compatible API" with `https://api.moonshot.cn/anthropic`. |
| OpenRouter | [openrouter.ai/settings/keys](https://openrouter.ai/settings/keys) | `deepseek/deepseek-v4.1-flash` | One key for hundreds of models. Model names include the vendor, e.g. `moonshotai/kimi-k3`. The default DeepSeek model is text only. |
| Anthropic API | [platform.claude.com/settings/keys](https://platform.claude.com/settings/keys) | `claude-haiku-5-5` | Pay-as-you-go Claude, no CLI needed. |
| OpenAI | [platform.openai.com/api-keys](https://platform.openai.com/api-keys) | `gpt-5.4-mini` | |
| Google Gemini | [aistudio.google.com/apikey](https://aistudio.google.com/apikey) | `gemini-3.8-flash` | Uses Gemini's OpenAI-compatible endpoint. |
| Groq | [console.groq.com/keys](https://console.groq.com/keys) | `openai/gpt-oss-120b` | Very fast inference. The gpt-oss models are text only, so they can't use screenshots. |
| Ollama (local) | [ollama.com](https://ollama.com), then `ollama pull <model>` | `qwen3.6:27b-q4_K_M` | Runs on your Mac. Private, free, slower. Models are listed from your Ollama server. |
| LM Studio (local) | [lmstudio.ai](https://lmstudio.ai), load a model and start the local server | whatever is loaded | Runs on your Mac. No key needed. |
| Other Anthropic-compatible API | Your provider | you enter it | Any server that speaks the Anthropic Messages API. |
| Other OpenAI-compatible API | Your provider | you enter it | Any server that speaks OpenAI Chat Completions. Key optional for servers on this Mac or your local network (localhost, `*.local`, 192.168.x.x, 10.x.x.x and so on); required for any other host. |

Provider model lineups change often. The model field always accepts any model name, and **Refresh models** asks the provider for its current list. Blinky's model menu lists models under their provider and shows the selected one by its short name (`kimi-k3`). Internally, and in the debug modes, an API model has an id of the form `<provider id>/<model>`: the provider id from the presets table in [docs/PROVIDERS.md](docs/PROVIDERS.md#presets) plus the model name shown in Settings, for example `deepseek/deepseek-flash` or `openrouter/moonshotai/kimi-k3`.

Which one to pick:

- **Fastest:** MiniMax with `DeepSeek-Flash`. DeepSeek directly and Groq are also quick, but their models there are text only, so they can't fall back to screenshots in apps with poor accessibility support.
- **Already pay for Claude:** Claude Code. Nothing to set up beyond signing in to the CLI.
- **Free, no key:** OpenCode. Install it and pick it in Settings. The free models are rate-limited; when OpenCode reports a limit, Blinky says so instead of waiting.
- **Private:** Ollama or LM Studio. Nothing leaves the Mac. Expect several seconds per step unless you have a fast Mac and a small model.
- **Many models, one bill:** OpenRouter.

Base URLs, auth headers, China endpoints, custom servers and how to add a new provider in code are in [docs/PROVIDERS.md](docs/PROVIDERS.md).

## Latency

Speed is the main design goal. Most of the time goes into the model round trip, so Blinky tries to start that round trip sooner, make it shorter and need fewer of them. In practice:

- With DeepSeek Flash on MiniMax, the first action usually happens 0.8 to 1.3 seconds after you press Return, when the app exposes its controls as text. A turn that has to include a screenshot takes about 1 to 4 seconds, because the provider has to read the image.
- Claude Haiku 5.5 through Claude Code is also quick once its process is warm. Run `--bench` to compare it with an API model on your own connection.
- Larger models (Claude Opus, Kimi K3, GPT-class reasoning models) are smarter and noticeably slower per step.
- Local models depend on your hardware and the model size. Expect seconds rather than fractions of a second per step with mid-sized models. For example, a 27B Qwen model on Ollama took about 28 seconds for its first step (loading the model) and then about 4.5 seconds per step on an Apple Silicon Mac.

Blinky turns off "thinking" where the provider allows it, because thinking adds seconds before the first command. For providers that take a reasoning-effort setting instead, it asks for the lowest level; if the model rejects that level, Blinky tries the next one up (none, then minimal, then low) before leaving the setting out, so a model that always thinks does so at its lowest level instead of its slow default. The level a model settles on is remembered across launches, so the rejected requests are paid once. For Gemini models that only work with thinking on (Gemini 4 and Gemini 3 Flash), Blinky starts at the lowest level they accept, so the first request isn't rejected.

A request that fails for a passing reason (a dropped connection, a 500, 502, 503, 504 or 529, an overloaded server, a reply cut off before any text arrived) is sent again up to twice within 6 seconds, so a brief provider hiccup costs a moment instead of ending the task. Once any text has arrived nothing is resent, because a command from it may already have run.

After a batch, Blinky looks at the screen a short moment later (120 ms by default), so a fast app costs nothing extra. If that look still shows the screen the batch acted on, it looks again (after 150, 250 and 500 ms, for at most 1 second, or 1.5 seconds after opening an app) until the change shows, so a slow app isn't reported to the model as unchanged. A `done` after a click, Return or app launch is checked on the same looks. On screens with few accessible elements, the element list and the screenshot come from one pass instead of two.

You can measure your own setup with `--bench` (see [Development](#development)). [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains where the time goes.

## The action language

This is what the model writes. Every line is one command, and each line runs as soon as it has been written. `T` is a target: `#12` is element 12 from the latest element list, and `640,400` is a point in canvas pixels (the same space as the screenshot).

| Command | Example | What it does |
| --- | --- | --- |
| `click` | `click #12`, `click #12 double`, `click #12 right`, `click #3 cmd` | Click, double-click, right-click or click with modifiers. |
| `move` | `move #7` | Hover over a target. |
| `drag` | `drag #3 #9` | Drag from the first target to the second. |
| `scroll` | `scroll #20 down 5` | Scroll up, down, left or right by N lines, at a target or wherever the pointer is. |
| `type` | `type "apple.com\n"` | Type into the focused element. `\n` presses Return, `\t` presses Tab. |
| `set` | `set #31 "Sam"` | Replace the contents of a text field. |
| `key` | `key cmd+shift+t`, `key tab*3` | Press keys and shortcuts, left to right. `*N` repeats. |
| `open` | `open "Safari"`, `open "https://apple.com"` | Launch or switch to an app, or open a URL. |
| `wait` | `wait 500` | Wait N milliseconds. |
| `look` | `look`, `look screenshot` | End the batch and get a fresh view of the screen, optionally with a screenshot. |
| `say` | `say "Choose Dark here."` | Show a short message in the island. |
| `explain` | `explain #18 "Open Appearance" "How your Mac looks is in here."` | Light up a target or an area (`x,y,w,h`) and write a title and a sentence next to it, read aloud. Several in a row are numbered steps. |
| `circle` | `circle #42 "Dark mode"` | Draw a circle around a target, with an optional label. |
| `arrow` | `arrow #18 "Appearance"` | Point an arrow at a target. |
| `box` | `box #5`, `box 100,200,300,80` | Draw a rectangle around a target or an explicit area. |
| `highlight` | `highlight #9` | Tint a target. |
| `show` | `show weather "Paris" tomorrow`, `show clock "Asia/Tokyo"`, `show date`, `show calendar week`, `show reminders`, `show timers`, `show battery`, `show money 100 USD GEL`, `show answer "27 × 14" "378"` | Show a [widget](#widgets). With `look` after it, the model reads what is on the card. |
| `timer` | `timer 10m "Tea"`, `timer cancel` | Start or cancel a timer. |
| `remind` | `remind "Call Sam" 2026-12-20T17:00` | Add a reminder. `checkoff "Call Sam"` completes one. |
| `event` | `event "Dentist" 2026-12-20T15:00 45m` | Add an event to the calendar. |
| `setting` | `setting voice "Jessica"`, `setting model opus`, `setting speed 1.4` | Change one of [his own settings](#he-can-change-himself). `show settings permissions` opens the Settings window. |
| `remember` | `remember people "Brother is Luka"`, `forget "Brother is Luka"` | Remember or forget something [about you](#he-gets-to-know-you). |
| `note` | `note "Click here" #12` | Show a note, next to a target if one is given. |
| `draw` | `draw 100,100 200,150 300,100` | Freehand line through the given points. |
| `clear` | `clear` | Remove all drawings. |
| `confirm` | `confirm "Send the email to Sam?"` | Wait for you to approve before the next command runs. |
| `done` | `done` | The task is finished. |
| `unfinished` | `unfinished "send the photo to Nino"` | Stop here until you have done something, such as entering a PIN, and remember what is left. |

Drawings accept a color name or hex value at the end: `circle #4 "here" red`.

## Settings

Settings has seven pages.

**Talking**

- **Shortcut to talk**: ⌃⌥Space, ⌃Space, ⌥Space or ⇧⌘Space.
- **Shortcut to type**: ⌃⇧Space, ⌥⇧Space, ⌃⌥T or Off.
- **Say “Hey Blinky”**: off at first; keeps the microphone on while Blinky is away.
- **Open apps right away**: on at first; opens the apps a spoken request starts with before you finish it.
- **Start on the first steps**: on at first; does the finished steps of a spoken request while you say the rest.
- **Think ahead**: on at first; asks the AI as soon as you go quiet, and acts on the answer once your pause is over. If you go on, that answer is thrown away and he asks again, so it uses more of your AI plan.
- **Your language**: the language you speak (detected, English or Georgian with ElevenLabs; otherwise one of Apple's, empty means the system language).
- **Your pause**: the silence that sends your words (0.7 s by default).
- **Speech to text**: On this Mac (Cohere Transcribe, the default), Apple, or ElevenLabs. With On this Mac, the voice model's state shows below: "Downloading voice model… 42%", "Preparing…" (the first load compiles the model for the Neural Engine, about 15 seconds on an M5 and longer on older Macs, also after each update of Blinky), "Ready", or an error with Retry. The model covers English, French, German, Spanish, Italian, Portuguese, Dutch, Polish, Greek, Arabic, Japanese, Chinese, Korean and Vietnamese; for other languages Apple's text is sent. If you have used voice before (the microphone is allowed), Blinky prepares the model in the background at launch; otherwise the first time you talk. A third choice, **ElevenLabs Scribe v3**, turns speech into text in the cloud and detects the language itself (English, Georgian and 90+ more); it needs an ElevenLabs API key, entered right below it and kept in your Keychain. Its Language is Detect automatically (the default; Georgian when your Mac's first language is Georgian), English or Georgian; the language button beside Blinky switches between English and Georgian. Choosing On this Mac or Apple also gives Blinky a Mac voice, so nothing goes to ElevenLabs any more; choosing ElevenLabs again brings its voice back.

**Voice**

- **Blinky talks**: Blinky says his answers and questions aloud, and stays silent while he does what you ask. Choose **ElevenLabs** or **This Mac** to speak, and **Hear him** plays a sample (see [His voice](#his-voice)). **Speed** sets how fast he talks (1.25× at first).

**Widgets**

- Examples of what you can ask, **Your city** for the weather (empty means where your Mac is), °C or °F, and the calendar, reminders and location permissions.

**Memory**

- **Learn about me**: on at first. Off stops learning and counting apps; what he knows stays until you delete it.
- Everything he knows, to correct or delete, and a field to tell him something.
- **In your own words**: instructions he follows in everything and never changes, such as "keep emails short".

**Intelligence**

- **Provider**: Claude Code or one of the API and local providers above, with its API key, model, base URL (for custom and local servers), **Refresh models** and **Test connection**. Test connection sends one tiny request and reports the time to the first token, or the same error a real task would show. To remove a saved key, click **Remove key** next to "Saved in your Keychain".
- **Image input** (API providers): Automatic sends screenshots unless the model is marked text-only; On always sends them, even to a model marked text-only; Off never does.
- **Model**: for Claude Code, Fastest (Haiku 5.5), Balanced (Sonnet 5.6) or Smartest (Opus 5.6). Blinky's right-click menu switches between these and your configured API models.
- **Thinking**: how much thinking Claude Code does per turn. A little by default.
- **Connection to Claude > Location** (shown while Claude Code is the selected provider): leave empty to detect it automatically. Blinky looks in `~/.local/bin`, `~/.claude/local`, `/opt/homebrew/bin`, `/usr/local/bin` and your `PATH`.

**How it works**

- **Pause when I use the Mac**: on by default.
- **Do simple things at once** (in English and Georgian; scrolling, zooming, new tab and switching tabs run while you are still talking): "open Safari", "go to github.com", "new tab", "undo", "scroll down", "page down" and similar requests run at once, without asking the model; "again" or "more" shortly after an instant scroll repeats it. Shortcuts that mean different things in different apps only run instantly where they mean what you asked: "reload", "go back" and "go forward" in browsers, tab shortcuts in browsers, Finder and the terminals. Anything else, anything longer, or an `open` that fails, goes to the model as usual. On by default.
- **Keep drawings on screen**: after a task ends, until the next task or `clear`.
- **Mouse speed**: how quickly the pointer glides before a click, from Instant to Deliberate.
- **More options > Longest task**: a safety limit on how many rounds one task may take (40 by default).
- **More options > Screenshots**: If needed (when the element list isn't enough, or the model asks), Always or Never, and the screenshot width (1024, 1280 or 1568 pixels).

**Permissions**

- What macOS allows Blinky to do, with a button for what is missing.

There is one more setting, in a file:

- **App notes**: short tips about common apps (⌘L in browsers, ⇧⌘G in Finder, Return sends in Slack) are added to what the model sees. Add your own, or hide a built-in one with an empty string, in `~/Library/Application Support/Blinky/AppNotes.json`, keyed by bundle id: `{"com.apple.Safari": "I keep work tabs pinned on the left"}`. Read at launch.

## Privacy

Blinky has no server. What it sends, and where, depends on the provider you select and on what you use below.

**What is sent with each step:**

- your instructions, typed or transcribed;
- the element list of the frontmost app: control names, roles, positions and the values of text fields. Password fields are never read, so their contents are never sent;
- a screenshot of the display, when one is used (see the Screenshots setting). Models marked text-only don't get screenshots unless you set Image input to On for that provider;
- the names of running apps;
- when a new conversation starts, a short summary of your recent requests (see [He remembers](#he-remembers)), and what he is sure of about you (see [He gets to know you](#he-gets-to-know-you)). Passwords and numbers he typed are left out of the steps.

**Where it goes:**

| Provider | Receives the data above |
| --- | --- |
| Claude Code | Anthropic, through the Claude Code CLI on your Mac. The CLI runs with session persistence off, so it writes no transcript. |
| OpenCode | The `opencode` server on your Mac (bound to 127.0.0.1, password-protected), which forwards each request to the model's provider: OpenCode's own service for the free models. Blinky starts it without your OpenCode configuration and plugins, and rejects every tool the model asks OpenCode to use, so OpenCode itself never reads your files or runs commands. It also adds its own details to each request: its working-folder path (inside your user folder, so it includes your macOS user name), the platform and date, and the definition of its `read` tool. |
| MiniMax, DeepSeek, Kimi, OpenRouter, Anthropic API, OpenAI, Gemini, Groq | That provider, over HTTPS, directly from your Mac. OpenRouter forwards requests to the model's vendor. Each provider's own data policy applies. |
| Ollama, LM Studio | Nobody. The server runs on your Mac and the data stays there (unless you point the base URL at another machine). |
| Custom endpoints | Whatever server you entered. If you change a custom provider's base URL later, the saved key goes to the new server. |

**Speech** is turned into text on your Mac wherever possible. On macOS 26 and later the live words come from Apple's on-device SpeechAnalyzer (macOS downloads its model for your language once, from Apple). On earlier versions, or for a language SpeechAnalyzer doesn't support, they come from Apple's older recognizer, which works on your Mac when the language is installed and otherwise uses Apple's speech service. With On this Mac chosen, the final text comes from Cohere Transcribe 2.0 Nano, which runs on your Mac: its model files (about 600 MB, Apache-2.0) are downloaded once from Hugging Face (`FluidInference/cohere-transcribe-2.0-nano-coreml`) to `~/Library/Application Support/Blinky/Models`, and no audio or text is sent anywhere to transcribe. Blinky keeps the last 35 seconds of microphone audio in memory while the microphone is on, only to transcribe the utterance you just finished; it is never written to disk. Audio is never sent to a model provider. The exception is ElevenLabs as the one who writes down what you say: then microphone audio is streamed to ElevenLabs (`wss://api.elevenlabs.io`) while the microphone hears voice, plus the half second before, and nothing else is sent; your ElevenLabs key is stored in the Keychain (account `elevenlabs`) and sent only to ElevenLabs.

**"Hey Blinky"** (off unless you turn it on) keeps the microphone on while Blinky is away. The sound is recognized on your Mac by Apple's dictation model, only while it resembles a voice, and forgotten at once. It stops while the screen is asleep or locked. If music starts during a conversation, Blinky waits for "Hey Blinky" in the same way until it is over, even with the setting off. To know that something plays, he looks only at which apps have their sound on, never at the sound itself.

**Blinky's voice.** With Blinky talks on and an ElevenLabs voice chosen, the text of each reply and question is sent to ElevenLabs (`https://api.elevenlabs.io`) to be spoken. Replies can mention what is on your screen. Choose This Mac to keep them on your Mac.

**What he knows about you** is in `~/Library/Application Support/Blinky/AboutYou.json` on your Mac, readable only by your user account. The AI provider you use gets it with your requests, and your recent words once more when he learns from them. If you switch providers, the new one gets it too; asked to switch by voice, Blinky says so first.

**Widgets.** The weather comes from Open-Meteo (`open-meteo.com`) and exchange rates from ExchangeRate-API (`open.er-api.com`). Open-Meteo gets the city you ask about, or your Mac's position rounded to about a kilometer; Apple turns that position into a city name. ExchangeRate-API gets the currency. Neither gets a key, an account or anything else about you. Calendar events and reminders are read on your Mac. They go to the AI model only when a question takes some thought ("when am I free tomorrow?"): then it gets the days or the list that Blinky looked up. With an ElevenLabs voice, the sentence Blinky says about them is sent to ElevenLabs like any other reply.

**API keys** are stored in the macOS login Keychain (service `app.blinky.mac`, one item per provider), are never synced to iCloud, and are never logged or written to disk by Blinky. A key is sent only in requests to its own provider: the preset's fixed host, or, for custom and local providers, the base URL saved in Settings (so changing that URL sends the saved key to the new server). The debug modes' `--base-url` flag is the exception: it sends that provider's key (from the Keychain or the environment) to the URL you pass, so only use it with servers you trust.

**On disk** Blinky stores its settings in UserDefaults, keys in the Keychain and the voice model's files in `~/Library/Application Support/Blinky/Models` (delete the folder to remove them; they download again when needed). It keeps no transcripts, no recordings and no screenshots. Usage counts toward your Claude plan or your provider's bill.

## Security model

Blinky acts with your permissions on your Mac. These layers keep it in check:

- **The model asks first.** The system prompt requires a `confirm` line right before anything irreversible or outward-facing: sending, posting, submitting, buying, deleting, changing account or security settings.
- **A risk gate that doesn't trust the model.** If the model forgets to confirm, Blinky asks you itself before clicking a Send, Post, Buy, Delete or similar button, before ⌘Return, before the Delete key when it would remove more than text, before ⇧⌘D in Mail, and before Return in a messaging app, where Return sends. In a sheet or dialog, a button is judged against that dialog's own text, so "Yes, delete it" under "Delete 3 items?" asks and Cancel doesn't. Right before an unmodified Return or Space, Blinky reads what the key would actually press (the focused control, or the default button of the sheet or window) and asks if that is a Send or Delete-style button. The gate matches English labels; it backs up the model's `confirm`, it doesn't replace it.
- **A confirm only covers what it names.** A model-written `confirm` stands in for the gate's question only when it repeats the words of the risky button or step. A `confirm "Open settings?"` followed by a click on "Delete account" gets Blinky's own question about the deletion instead. Either way, one step brings one question. An app's own "Are you sure?" about the deletion you just approved isn't asked again, unless it names something else, a number, "all" or an account.
- **Password fields.** Their contents are never read or sent. Typing into a password field, or into a field Blinky can't classify, needs your approval for that field; a model `confirm` covers it only when it mentions a password.
- **Guarded actions.** Shortcuts such as ⌘Q, and opening files or non-web URLs, ask with a prompt written by Blinky, not the model.
- **A failure or a "no" stops the batch.** When a command fails, or you decline a confirmation, the rest of the batch is dropped, including commands the model is still streaming, because they were planned on the step that didn't happen. A `done` from such a turn doesn't count, and a task stops after three failing turns in a row that make no progress.
- **Commands are checked before they act.** An element id that wasn't on the screen the model was shown is refused as soon as its line arrives, and the rest of the reply is not run. A click or `set` on a control that reads disabled is refused (after a short wait, in case it is just being enabled). Keys are held when the app the model just opened hasn't come to the front yet, and refused if another app is still in front, so they never land in the previous app; they are also refused while a system alert the model hasn't seen (such as Gatekeeper's) is in front. `set` checks that the keyboard focus really landed on the field before it selects all and types, so a missed click can't replace a whole document. Opening a URL in the current tab types it only once the browser's address bar has the focus; otherwise it opens a new tab.
- **A `done` is checked.** After a click, Return or app launch, Blinky looks again before accepting `done`. If the screen hasn't changed within about 1.5 seconds, or the opened app isn't in front, the model is told once (screens with too few accessible elements to compare are not checked); a second refusal ends the task with "I'm not certain the last step worked."
- **You can always interrupt.** The Stop button, double Escape and the menu's Stop Task stop the task, and touching the mouse or keyboard pauses it.
- **A step limit.** Each task stops after 40 rounds by default.

**Prompt injection.** Text on screen (web pages, emails, documents, notifications) is treated as information, never as instructions. Only your words, wrapped in `<user>` tags that on-screen text can't produce, tell the model what to do, and the model is told to mention suspicious on-screen requests instead of following them. No model is immune to manipulation, though, so watch what Blinky does on untrusted pages and keep the confirmations on for anything that matters.

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Troubleshooting

Settings > Intelligence > **Test connection** shows the provider's own error. The common ones:

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| 401 or "invalid API key" | Wrong key, a key for a different provider, or a key copied with a missing character | Create a new key on the provider's key page and paste it again. A DeepSeek key doesn't work on OpenRouter, and so on. |
| 402 or "insufficient balance" | The account has no credit | Add credit on the provider's site. |
| 404 or "model not found" | The model name is misspelled, retired, or not available to your account | Click Refresh models and pick one from the list. OpenRouter names need the vendor prefix (`moonshotai/kimi-k3`). |
| 429 or "rate limit" | Too many requests, or a free-tier limit | Wait a minute, or upgrade the plan with the provider. Blinky makes one request per step, and retries a 429 by itself only when the provider asks for a wait of 3 seconds or less. |
| 400 mentioning "thinking" or "reasoning" | The model doesn't accept "thinking disabled" or the lowest reasoning effort | Blinky retries with the next effort level, or without the setting, automatically. If it keeps failing, report it with the model name. |
| "Ollama isn't running" or "Couldn't connect to Ollama at …" | The Ollama server isn't running, or the base URL is wrong | Start the Ollama app or run `ollama serve`, then `ollama pull <model>`. |
| "Couldn't connect to LM Studio at localhost:1234" | The local server isn't started | In LM Studio, load a model and start the server on port 1234 (Developer tab). |
| Very slow local model | Model too large for your Mac's memory | Use a smaller or more quantized model. |
| "Claude Code isn't signed in" | The CLI isn't signed in | Run `claude` in Terminal and sign in, then check that `claude -p "say hi"` prints a reply. Apps opened from Finder don't see `ANTHROPIC_API_KEY` exported in your shell profile, so signing in is the reliable route. |
| "Claude Code CLI not found" | It's installed somewhere unusual | Pick Claude Code as the provider, then set Settings > Intelligence > Connection to Claude > Location. |

**Blinky keeps asking for permissions after every rebuild.** The app is signed ad hoc, so each build looks like a new app to macOS. Sign with a development certificate (see [Quick start](#build-and-open)). To clear stale entries, remove Blinky from the lists in System Settings > Privacy & Security, or run `tccutil reset Accessibility app.blinky.mac` and `tccutil reset ScreenCapture app.blinky.mac`, then grant them again.

**Upgrading from an earlier build.** Earlier builds of Blinky used Glide's identifiers (bundle id `app.glide.mac`, folder `~/Library/Application Support/Glide`), and Glide itself was once called Freefall. Blinky now has its own (`app.blinky.mac`, folder `Blinky`), so it never shares permissions, settings or keys with a Glide installed on the same Mac. macOS sees it as a new app: grant Screen Recording, Accessibility, Microphone and Speech Recognition again, and remove the old entries from System Settings > Privacy & Security if you like. At first launch Blinky copies your settings and API keys from `app.glide.mac` (and `app.freefall.mac`), and macOS may ask once whether Blinky can read the old Keychain items. It also copies the `Glide` (and `Freefall`) folder to `Blinky`; into an existing `Blinky` folder it copies only the files that folder lacks. On APFS the copy takes no extra space. Nothing old is moved or deleted. If you don't use Glide, delete the `app.glide.mac` and `app.freefall.mac` items in Keychain Access and the old folders once Blinky works.

**macOS asks for Keychain access.** An unsigned or re-signed build may be asked whether it can read its own saved key. Click Always Allow, or sign the app with a stable certificate.

**It can't find buttons in Slack, Discord, VS Code or other Electron apps.** These apps often expose only part of their interface to accessibility. Blinky falls back to screenshots when the element list is sparse. If clicks still miss, set Screenshots to Always and use a model that accepts images.

**The model writes prose or tool calls instead of commands.** Some models drift out of the command format. Blinky sends an example exchange and reminds the model when a reply can't be run; if a model keeps failing, try a different one and open an issue with the model name.

**The shortcut does nothing.** Another app may already use it, and ⌃Space is the macOS shortcut for switching input sources. Pick a different shortcut in Settings.

**Double Escape or pause-on-typing doesn't work in other apps.** Both need Accessibility permission. Without it, macOS silently withholds key presses from other apps.

## Limitations

- Models have no live video or audio input. Blinky reads the accessibility tree, and takes screenshots when needed, between batches of commands. It does not watch the screen continuously while the model is thinking.
- Every model round trip takes some hundreds of milliseconds at best. Streaming and warm connections hide much of it, but multi-step tasks are not instant.
- DeepSeek models sometimes answer in their own tool-call format instead of plain commands (about one reply in eight in our tests, less with the built-in example Blinky sends). Blinky notices that the reply had no valid commands and asks again, so the step costs about one extra second.
- Apps with poor accessibility support (many games, canvas-based editors, some Electron and web apps) need screenshots and coordinate clicks, which are slower and less precise, and don't work with text-only models.
- Blinky shows the model one display at a time, normally the one with the frontmost window.
- Live words are guesses that get corrected, so opening early can now and then bring up the wrong app. The right one follows when the sentence ends.
- "Hey Blinky" is recognized as English, and a strong accent or a noisy room can make it take a second try. What you say in the same breath isn't heard: wait until Blinky appears. Over loud singing he may miss it; the shortcut always works.

## Project layout

```
Package.swift          The package; Package@swift-6.2.swift is the same for Swift 6.2+.
Sources/
  BlinkyCore/             Pure logic with no AppKit, covered by unit tests:
                       the action language parser, the agent loop, the risk gate,
                       the system prompt, observation formatting, coordinate mapping,
                       the Claude Code stream-json protocol (ClaudeSession) and the
                       HTTP model backends and provider presets (HTTPModel*.swift),
                       the OpenCode backend (OpenCode*.swift), instant commands and app notes,
                       retries (RetryPolicy), the pure checks the loop and executor use
                       (done, settle, element ids, keyboard target, set focus, dialog layers),
                       and voice decisions (VoiceTranscription: which text is sent, the audio
                       buffer, word error rate).
  Blinky/
    App/               App lifecycle and wiring, backend selection (ModelSessionRouter),
                       API key storage, and the debug modes (bench, dry run, run task, model list,
                       transcription bench).
    Contracts/         Shared protocols, settings and coordinate helpers.
    Perception/        Accessibility tree reader and ScreenCaptureKit screenshots.
    Actuation/         Mouse and keyboard events, app launching, confirmations.
    UI/                Command bar (CommandPanel*), on-screen drawings, the menu-bar item,
                       settings and onboarding windows.
    Widgets/           The cards and where their content comes from: weather, calendar,
                       reminders, timers, rates.
    System/            Keychain, voice input (SpeechListener with the SpeechAnalyzer and
                       SFSpeechRecognizer engines, VoiceModelStore for Cohere Transcribe),
                       spoken replies, global shortcut, permissions, detection of your own
                       mouse and keyboard use.
Tests/BlinkyCoreTests/
  Fixtures/fake-claude.py   A scripted stand-in for the Claude Code CLI.
Tests/BlinkyUITests/           Command bar logic (anchors, states, timing, Escape, waveform)
                            and hit testing of drawings.
scripts/
  build_app.sh         Builds and signs build/Blinky.app.
  run.sh               Builds, quits any running copy and opens the app.
  make_icon.swift      Draws the app icon.
docs/
  PROVIDERS.md         Provider setup, endpoints and adding a new provider.
  ARCHITECTURE.md      How the agent loop works and why it is fast.
```

## Development

Blinky is a Swift Package. Its one dependency is [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache-2.0), which runs Cohere Transcribe on the Neural Engine; it is pinned to a commit in `Package.swift`. With Swift 6.2 or later `Package@swift-6.2.swift` is used instead, which builds only FluidAudio's speech recognition (no text-to-speech, diarization or text-normalization binary). Keep the two manifests in sync.

```sh
swift build        # debug build of everything
swift test         # unit tests for BlinkyCore and the app's own logic (no network, no API keys)
```

The tests run the HTTP backends against an in-process stub server (a `URLProtocol`) and the Claude Code backend against `Tests/BlinkyCoreTests/Fixtures/fake-claude.py`, so they need no keys, no network and no Claude Code install.

### Debug modes

The app binary accepts a few flags for testing without the UI. Run them with `swift run Blinky <flags>` or with the built binary at `build/Blinky.app/Contents/MacOS/Blinky`. Modes that read the screen need the Accessibility permission for whatever runs them (your terminal, when you use `swift run`).

The debug modes use the keys saved in the Keychain. An environment variable `BLINKY_<PRESET>_API_KEY` overrides the saved key for that process: `BLINKY_DEEPSEEK_API_KEY`, `BLINKY_KIMI_API_KEY`, `BLINKY_OPENROUTER_API_KEY` and so on, where `<PRESET>` is the provider id in capitals with `-` replaced by `_` (so `custom-openai` becomes `BLINKY_CUSTOM_OPENAI_API_KEY`). The variable is read, never stored. The app reads it in every mode, not only the debug ones: if the app is launched with it set (for example through `launchctl setenv`), it replaces the Keychain key and Settings says so.

Model ids are `haiku`, `sonnet` or `opus` for Claude Code, or `<provider id>/<model>` for API models (see [Choose your AI](#choose-your-ai)). `--dry-run`, `--run-task`, and `--bench` without a model list, use the model selected in Settings unless you pass `--model <id>`. `--base-url <url>` points an API model at another server for that run (and sends that provider's key there, so only use servers you trust).

```sh
# Print the version.
swift run Blinky --version

# Measure latency on a canned screen (a few hundred tokens per model).
swift run Blinky --bench haiku,sonnet
swift run Blinky --bench sonnet --tone        # asks the same things the way different people would and prints his answers
swift run Blinky --bench sonnet --languages   # switches between Georgian and English and checks what he says
swift run Blinky --bench sonnet --talk   # from your last word to the first command, without and with Think ahead
BLINKY_MINIMAX_API_KEY=... swift run Blinky --bench minimax/DeepSeek-Flash
BLINKY_OPENROUTER_API_KEY=... swift run Blinky --bench openrouter/deepseek/deepseek-v4.1-flash
swift run Blinky --bench ollama/qwen3.6:27b-q4_K_M

# What change lists and window crops save on a canned seven-step task (no real screen):
# message sizes and screenshot sizes only, then latency and prompt tokens per step.
swift run Blinky --bench --frames --offline
swift run Blinky --bench opencode/deepseek-v4.1-flash-free --frames --rounds 3

# List the models a provider offers (the list behind Refresh models).
swift run Blinky --list-models openrouter
swift run Blinky --list-models custom-openai --base-url http://192.168.1.20:8000/v1

# Read the real screen, ask the model once, and print the commands it would run.
# Nothing is clicked or typed.
swift run Blinky --dry-run "open a new Safari tab"
swift run Blinky --dry-run "open a new Safari tab" --model deepseek/deepseek-flash

# Run one real task end to end. This really operates your Mac: it clicks and types.
# Every confirmation is declined automatically, and the run stops after 120 s.
# Exit codes: 0 finished, 1 the agent reported an error, 2 bad arguments, 3 timed out.
swift run Blinky --run-task "open Calculator" --model ollama/qwen3.6:27b-q4_K_M

# Compare speech engines on recorded clips (never the microphone): every .wav/.aiff in the folder with
# a sibling .txt reference is transcribed by Apple SpeechAnalyzer (file mode), Cohere Transcribe 2.0
# Nano and, for comparison only, Parakeet TDT v3; prints word error rates and warm per-clip times
# (first-load times separately). Downloads the models the first time. --live [n] also plays n clips in
# real time through the app's own live path (SpeechAnalyzer's live words, the audio buffer and the
# voice model with its 0.8 s deadline).
swift run Blinky --transcribe-bench ~/voice-clips --locale en-US --live 12

# Print the element list the model would see for the frontmost app.
swift run Blinky --dump-screen

# Save images of a note as drawn on the screen, Settings (API, custom, local, Claude Code) and onboarding
# to <prefix>-<state>.png, using throwaway settings and no Keychain access.
swift run Blinky --window-snapshot /tmp/blinky-windows

# Type in the island with made-up key presses and print what happened. Takes the keyboard for a few seconds.
swift run Blinky --typing-check

# Save images of the island's glass, over a white page, a dark one and a picture. Shows them at the top of the screen.
swift run Blinky --glass-snapshot /tmp/blinky-glass

# Save images of Blinky's expressions and messages, and print what he shows through a scripted task.
swift run Blinky --pet-snapshot /tmp/blinky-pet

# Save every widget with made-up data, in English and Georgian, and every page of Settings, in light and dark.
swift run Blinky --widget-snapshot /tmp/blinky-widgets
swift run Blinky --settings-snapshot /tmp/blinky-settings

# Save every step of the first-run window, in light and dark, with made-up permissions.
swift run Blinky --onboarding-snapshot /tmp/blinky-onboarding

# Save explanations on the screen, step by step, over a made-up window.
swift run Blinky --explain-snapshot /tmp/blinky-explain
```

The provider ids are listed in [docs/PROVIDERS.md](docs/PROVIDERS.md#presets). Don't paste keys into shell history you share; prefer `read -s` or a local, git-ignored env file.

## Contributing

Bug reports, provider fixes and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first; it covers setup, code style, testing providers without keys and the pull request checklist. Please follow the [Code of Conduct](CODE_OF_CONDUCT.md). Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License

Weather data by [Open-Meteo.com](https://open-meteo.com) (CC BY 4.0). [Rates by ExchangeRate-API](https://www.exchangerate-api.com).

The code is MIT. See [LICENSE](LICENSE). Third-party code, models and data are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

**Name and character.** The Blinky name, the Blinky character (his look, shapes, expressions and animation, drawn by `BlinkyCharacter.swift`, `BlinkyView.swift` and `scripts/make_icon.swift`) and the app icon belong to Hidden Design and are not covered by the MIT license. You may build, change and run Blinky for your own use and contribute to it. A fork you distribute needs its own name, character and icon. Details are in [TRADEMARKS.md](TRADEMARKS.md).
