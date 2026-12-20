# Third-party notices

Blinky is MIT-licensed (see [LICENSE](LICENSE)). It builds on, links or downloads the following, each under its own license.

## Code

| Project | Used for | License |
| --- | --- | --- |
| [Glide](https://github.com/kendrekaran/glide) | The app Blinky is built on: the agent loop, perception, actuation and much of the code in this repository | MIT. The Glide contributors' copyright notice is kept in [LICENSE](LICENSE). |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | On-device speech recognition on the Neural Engine; the one Swift package dependency, pinned in `Package.swift` | Apache-2.0. FluidAudio's own third-party licenses are in its `ThirdPartyLicenses` folder. |

`scripts/build_app.sh` copies Blinky's LICENSE, FluidAudio's LICENSE and FluidAudio's `ThirdPartyLicenses` into every app bundle, under `Blinky.app/Contents/Resources/Licenses`. Anyone who redistributes a build should keep them there.

## Models

| Model | Used for | License |
| --- | --- | --- |
| Cohere Transcribe 2.0 Nano, Core ML conversion by FluidInference ([`FluidInference/cohere-transcribe-2.0-nano-coreml`](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml)) | Turning speech into text on the Mac | Apache-2.0. Not in this repository or the app bundle: downloaded from Hugging Face on first use. |

## Data and services

| Service | Used for | Terms |
| --- | --- | --- |
| [Open-Meteo](https://open-meteo.com) | Weather and place names for the weather widget | Data under CC BY 4.0; attribution in the README. |
| [ExchangeRate-API](https://www.exchangerate-api.com) (open access) | Currency conversion | Free with attribution ("Rates by ExchangeRate-API"); attribution in the README. |

Model providers (Anthropic, OpenAI, Google, DeepSeek, Moonshot, MiniMax, OpenRouter, Groq, ElevenLabs, OpenCode and others) are used only with the user's own account or key, under that provider's terms. Blinky is not affiliated with any of them.
