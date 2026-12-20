# Contributing to Blinky

Thanks for helping. Bug reports, provider fixes, documentation and code are all welcome. By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

For security problems, don't open a public issue; see [SECURITY.md](SECURITY.md).

Contributions are accepted under the MIT License. The Blinky name, character and icon stay Hidden Design's (see [TRADEMARKS.md](TRADEMARKS.md)), including changes you contribute to how he looks.

## Setup

You need macOS 14 or later and Xcode 16 or later, with Swift 6.0 or newer (or the matching command line tools, `xcode-select --install`); Xcode 26 (Swift 6.2) or later also builds the SpeechAnalyzer voice engine. The one third-party dependency is [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache-2.0), pinned to a commit in `Package.swift` and `Package@swift-6.2.swift` (keep the two manifests in sync), which runs the on-device voice model.

```sh
git clone <your fork> Blinky
cd Blinky
swift build
swift test
```

To run the app itself:

```sh
scripts/run.sh          # build, sign, quit any running copy, open build/Blinky.app
```

Sign the app with a development certificate (set `CODESIGN_IDENTITY`, or create a free Apple Development certificate in Xcode > Settings > Accounts). An ad hoc signature works, but macOS then asks for Accessibility and Screen Recording again after every rebuild.

## Where things live

- `Sources/BlinkyCore`: pure logic, no AppKit. The agent loop, the action language, the risk gate, the system prompt, observation formatting and the model backends (Claude Code CLI and HTTP). Everything here should be unit-testable.
- `Sources/Blinky`: the macOS app. Perception (accessibility, screenshots), actuation (mouse, keyboard, apps), UI, voice, Keychain and wiring.
- `Tests/BlinkyCoreTests`: unit tests for BlinkyCore.
- `docs/ARCHITECTURE.md` explains how the pieces fit; `docs/PROVIDERS.md` covers providers and how to add one.

If logic can live in BlinkyCore behind a protocol, put it there so it can be tested.

## Adding a language

Blinky is in English, with Georgian as a full second language. The AI answers in any language already; what needs words are the things Blinky understands by himself, without asking it. Each of these files has the English and Georgian words side by side, and a new language goes next to them:

- `Sources/BlinkyCore/InstantCommands.swift`, `SpokenOpening.swift`, `WindowCommand.swift`, `MusicCommand.swift`, `OpenPages.swift`: requests that run at once.
- `Sources/BlinkyCore/Widgets/WidgetWords.swift`, `InstantWidgets.swift`, `BlinkyWidget.swift`: widget questions and the sentences he says about them.
- `Sources/BlinkyCore/SpokenAnswer.swift`, `Farewell.swift`, `SpokenDictation.swift`, `SpokenSteps.swift`, `SelfSettings.swift`: yes and no, goodbyes, dictation, steps and settings changes.
- `Sources/BlinkyCore/RiskGate.swift`, `CleanWords.swift`: words that make an action risky, and swear words.
- `Sources/BlinkyCore/ReplyLanguage.swift`: telling which language a request is in.

Add tests next to the existing Georgian ones, and an `xx` code to `LanguageDefaults` if new installs should start in it. Ask in an issue first if you are unsure where something goes.

## Code style

Match the code around you. In particular:

- Swift 6.0 (Xcode 16) or later in Swift 5 language mode, macOS 14 APIs (newer ones behind `#available`, and SDK-only ones behind `#if compiler(>=6.2)`), no third-party packages besides FluidAudio.
- Doc comments (`///`) on types and on anything non-obvious. Explain why, not what.
- Small, focused helpers over long functions.
- No force unwraps of runtime data (network responses, accessibility values, user input, settings). Force-unwrapping a literal URL in a preset is fine.
- UI-facing and agent-loop code runs on the main actor; slow work (accessibility IPC, encoding, network) runs off it.
- User-facing messages are short, plain English, and say what to do next.
- Never print, log or persist an API key, and never put one in an error message, a test or a fixture. `HTTPModelConfig` redacts its key in descriptions; keep it that way.

## Tests

```sh
swift test                                   # everything
swift test --filter HTTPModelSessionTests    # one test class
swift test --filter ActionParserTests/testClick
```

The test suite needs no network, no API keys and no Claude Code install:

- **HTTP providers** are tested against `StubServer` and `StubURLProtocol` in `Tests/BlinkyCoreTests/HTTPModelSessionTests.swift` (Anthropic and Ollama format). OpenAI-format requests and the preset tests (headers, auth, text-only models) are in `Tests/BlinkyCoreTests/HTTPModelOpenAITests.swift`. A test creates a stub, registers a response (a status, headers and a streamed body, split into chunks if you like), builds an `HTTPModelSession` with the stub's `URLSession`, and then asserts on the recorded requests (URL, headers, JSON body) and on the events the session delivered. Use this to cover a new provider's request format, auth header, streaming format and error bodies. Copy the shape of a real response from the provider's documentation and replace any identifiers; never record real keys.
- **Claude Code** is tested against `Tests/BlinkyCoreTests/Fixtures/fake-claude.py`, a scripted stand-in for the CLI (see the comment at the top of that file for its magic words).
- **The agent loop** is tested with the mocks in `AgentControllerMocks.swift`.

Add or update tests for every behavior change in BlinkyCore. App-side changes (perception, actuation, UI) are hard to unit-test; describe how you tested them by hand in the pull request.

## Testing with real providers

Tests must never call real APIs. To try a provider by hand, use the app or the debug modes. Keys come from the Keychain (save them in Settings) or from `BLINKY_<PRESET>_API_KEY` for one process (preset id in capitals, `-` replaced by `_`, for example `BLINKY_CUSTOM_OPENAI_API_KEY`). Model ids are `haiku`, `sonnet`, `opus` or `<provider id>/<model>`. `--dry-run`, `--run-task` and `--bench` without a list use the model selected in Settings unless you pass `--model <id>`; `--base-url <url>` points an API model at another server for that run and sends the provider's key there.

```sh
swift run Blinky --version

# Latency on a canned screen, nothing on your Mac is touched.
BLINKY_DEEPSEEK_API_KEY=... swift run Blinky --bench deepseek/deepseek-flash
swift run Blinky --bench haiku          # Claude Code, uses your subscription

# The models a provider offers (the list behind Refresh models).
swift run Blinky --list-models openrouter

# One real turn against your actual screen; commands are printed, not run.
swift run Blinky --dry-run "open a new Safari tab" --model deepseek/deepseek-flash

# One real task end to end. This really clicks and types on your Mac. Confirmations are
# always declined and the run stops after 120 s (exit 0 finished, 1 error, 2 bad arguments, 3 timeout).
swift run Blinky --run-task "open Calculator" --model ollama/qwen3.6:27b-q4_K_M

# What the model sees for the frontmost app.
swift run Blinky --dump-screen

# Images of the command bar, Settings (API, custom, local, Claude Code) and onboarding,
# saved to <prefix>-<state>.png with throwaway settings and no Keychain access.
swift run Blinky --panel-snapshot /tmp/blinky-panel
```

`--dry-run`, `--run-task` and `--dump-screen` read the screen, so the process running them (your terminal, with `swift run`) needs the Accessibility permission; `--run-task` also needs it to click and type. Keep keys out of shared shell history and out of commits; `.env` and `*.key` files are git-ignored.

When you report latency, include the model id, the provider, your network and the `--bench` table.

## Pull requests

1. Open an issue first for large changes or new backends, so we can agree on the approach.
2. Keep pull requests focused: one fix or feature each.
3. Fill in the pull request template.

Checklist:

- [ ] `swift build` succeeds with no new warnings.
- [ ] `swift test` passes.
- [ ] New BlinkyCore behavior has tests; tests make no network calls and contain no real keys.
- [ ] No API key, token or personal data is printed, logged, committed or included in screenshots.
- [ ] Safety behavior (confirmations, risk gate, password fields) is unchanged, or the change is explained.
- [ ] README, `docs/` and `CHANGELOG.md` are updated if users or contributors would notice the change.
- [ ] App-side changes were tried in the running app; the PR says how.

## Releases

The version lives in three places: `scripts/build_app.sh` (`VERSION`), `Sources/Blinky/App/main.swift` (what `--version` prints) and `CHANGELOG.md`. Bump all three. Maintainers tag releases as `vX.Y.Z`.
