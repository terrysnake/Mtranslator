# Mtranslator · 译声

[简体中文](README.md) · English · [Install](#install) · [Try the sample](#try-the-sample) · [Commercial licensing](#license)

**Live bilingual captions for Apple silicon Macs.** Mtranslator listens to a video, a podcast or your microphone. Translate on your Mac with Apple or stream audio to OpenAI. Float captions over full-screen video, hear the translation aloud, or take the text with you as TXT or SRT.

Source available. Noncommercial use is free. [Commercial use requires prior written permission from the author and payment.](LICENSE)

> **Listening test, question one. What time does the train to London leave?**
>
> A. Eight.　 B. Nine.　 C. Hang on, go back five seconds.

If you went straight for C, welcome aboard.

![The built-in sample in Apple’s fast mode. The left pane reads “The train to London leaves at 9.” The right pane shows the Chinese translation.](Docs/AppleLocal.png)

## Install

You need an **Apple silicon Mac**. The app's interface is in Simplified Chinese. The labels in this guide match the controls on screen.

| Engine | Minimum OS | When to use it |
| --- | --- | --- |
| Apple 本地 · 极速 (Fast) | macOS 26 | Start here for live captions. Works offline once the models and language packs are installed. No API key needed. |
| Apple 本地 · 高质量 (High quality) | macOS 26.4 | Prefers Apple Intelligence and may take longer. The system may use the fast on-device model if the preferred one is unavailable. |
| OpenAI 实时 (Realtime) | macOS 14.2 | Detects the spoken language automatically. Sends audio to OpenAI and requires a connection and your own metered API key. |

**Download the app.** If a release includes `Mtranslator-arm64.zip`, unzip it and drag `Mtranslator.app` to Applications. Check the release notes for signing and notarization details. macOS may block a downloaded ad hoc build. You can also build it locally.

**Build from source.** Unzip the source archive or clone this repository. Select an Xcode installation with the macOS 26.4 SDK or later, even if you only plan to use OpenAI. In Terminal, go to the directory containing `Package.swift` and run these commands.

```sh
swift test
./Scripts/build.sh
open dist/Mtranslator.app
```

**Building and testing require no API key.** No source edits, `.env` file or developer account are needed. The script creates `dist/Mtranslator.app` with the required permission descriptions. The default build has an ad hoc signature and is not notarized.

The app uses Swift and [Swift Package Manager](Package.swift) with no third-party package dependencies. See the [release checklist](Docs/RELEASING.md) for packaging details.

## Try the sample

No API key ships with Mtranslator. Choose either of the following setups. The app remembers your last engine.

### Apple on-device, no key needed

1. Pick **Apple 本地 · 极速** next to the audio source. Choose 英语 (English) on the left and 中文 (Chinese) on the right.
2. Click **试译示例音频** (Try sample audio). Follow any prompts to download speech models and language packs. Your Mac generates a short clip. The sample uses **neither your microphone nor system audio capture**. The screenshot above shows the result.
3. The answer is **B**. Click the arrows between the languages and try again. The train now goes to Shanghai. Still nine o'clock. Remarkably punctual for a change of continent.

Once the models are installed, turn off Wi-Fi and try again. You can finally put these words in a test report with a straight face.

> Works on my machine.

### OpenAI Realtime, bring your own key

1. Select **OpenAI 实时** and click the gear. In 设置 (Settings), enter your [OpenAI API key](https://platform.openai.com/api-keys) and click 保存 (Save). Your project needs realtime translation access and available credit.
2. Click 完成 (Done), choose a target language and click 试译示例音频 (Try sample audio). An English target gets a Chinese sample. Other targets get an English sample.

**OpenAI receives the audio and charges for the synthetic sample too.** To check input levels for free, use 设置 → 本地音量检查 (Settings → Local level check).

## Translate live audio

1. **Choose one source.** 系统音频 (System audio) captures what your Mac plays, including a remote speaker's voice. 麦克风 (Microphone) uses the default macOS input for an in-person conversation.
2. **Choose languages.** For Apple, set both the spoken and target languages. A dimmed input language means speech recognition is unavailable for it. For OpenAI, choose just the target. Stop a session to change engines or languages. The app remembers your choices.
3. **Start.** Click 开始翻译 (Start), allow the requested audio permission and wait for 正在聆听 (Listening). Play the video or start speaking. Live translation clears any sample captions.
4. **Stop.** 停止翻译 (Stop) ends capture immediately and waits for the final words. 结束等待 (Stop waiting) may leave the last sentence incomplete.

The language menu includes Chinese, English, Japanese, Korean, French, German, Spanish, Portuguese, Italian, Russian, Hindi, Indonesian and Vietnamese. Supported on-device pairs depend on macOS and the installed models.

<details>
<summary>Could language number 14 be binary?</summary>

There are 10 kinds of people in the world. Those who understand binary and those who don't.

Mtranslator handles 13 languages so far. For binary, please consult the first group.

</details>

### Watch in full screen

Select 双语 (Bilingual), press **⇧ ⌘ L** to show the floating captions, then **⌘ M** to minimize the main window. Switch back to your player and enter full screen. The red window button quits the app.

![Floating captions show English above Chinese. The top-right controls adjust background transparency, reset the layout, stop translation and hide the overlay.](Docs/FloatingCaptions.png)

Drag the text or background to move the panel. Drag an edge or corner to resize it. Click ↺ to reset it to the bottom of the current screen. The app remembers the position and size. You can also choose 原文 (Original) or 译文 (Translation) and change the text size in the main window.

Click the half-filled circle at the top right of the panel, drag the slider, then click ✓ to hide it. You can also use 设置 → 悬浮字幕背景透明度 (Settings → Floating caption background transparency). The slider goes from 0% (opaque) to 100% (transparent). Text and controls stay visible. Changes apply immediately and are saved automatically. Click 恢复默认 (Restore Default) to return to 12%. Widen the panel if the reset button is hidden.

**Click ■ to stop. Clicking × only hides the panel. Capture continues, and so do API charges when using OpenAI.**

### Read, listen and export

- Pause auto-scroll in either column. When a speaker says “one last thing” for the third time, you can scroll back to the first one.
- Enable 朗读译文 (Read translation aloud) to hear finalized sentences in a Mac voice with Apple, or translated audio returned by OpenAI. Headphones help prevent feedback when using the microphone.
- Use the share menu to copy captions, export bilingual TXT or save the original and translated tracks as separate SRT files. Apple aligns both tracks to recognized speech intervals. OpenAI timings are estimated separately for each track. Time spent stopped is excluded.
- Restarting keeps earlier live captions and appends new ones. Wait for the last sentence, then **export before clearing or quitting**. Captions are not saved automatically.

| Shortcut in Mtranslator | Action |
| --- | --- |
| ⌘ Return | Start or stop translating |
| ⇧ ⌘ L | Show or hide floating captions |
| ⇧ ⌘ C | Copy bilingual captions |
| ⌘ S | Export bilingual text |
| ⌘ , | Open settings |

## Privacy and costs

Mtranslator starts idle and does not save your recordings. [Core Audio](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) captures system sound, including other apps and notifications, without capturing the screen. Make sure you have permission to capture audio and, if using a cloud service, to send it there.

- **Apple** uses [SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/) and [Translation](https://developer.apple.com/documentation/translation/translationsession/strategy) on your Mac. If a model is missing or the network drops, the app never switches to OpenAI automatically.
- **OpenAI** uses GPT-Realtime-Translate for translation and GPT-Realtime-Whisper for transcription. Streaming continues during silence, which also counts toward usage. See the [translation guide](https://developers.openai.com/api/docs/guides/realtime-translation/), [usage dashboard](https://platform.openai.com/usage) and [pricing](https://openai.com/api/pricing/).
- **API keys** are stored in your macOS Keychain. Clearing the clipboard after import leaves third-party clipboard history untouched. Removing a key locally does not revoke it at OpenAI.
- **Automatic stop** defaults to two minutes of silence. Settings also offers 30 seconds, five minutes or never. Music or background noise can keep a session running. Stop it when you finish.

## Troubleshooting

<details>
<summary>A QA engineer walks into a bar. Why are there no captions?</summary>

They order one beer, zero beers, −1 beers and 2³² beers. The captions stay blank.

The bartender glances at the Mac.

“You've got System Audio selected. Would you like me to call you?”

For a conversation in the room, choose 麦克风 (Microphone). If the bartender is on a video call, 系统音频 (System audio) will do nicely.

</details>

<details>
<summary>No captions. Is it the input or the translation?</summary>

Try the sample first. If live captions are already visible, export and clear them to bring the sample button back. If the sample works, play something with speech and open 设置 → 本地音量检查 (Settings → Local level check). It checks the selected input locally for about ten seconds without using the API.

If the meter stays flat, check Screen & System Audio Recording or Microphone in System Settings → Privacy & Security. Restart the app after changing permissions. Stop and start capture after switching Bluetooth headphones or default audio devices. Some protected media cannot be captured.

</details>

<details>
<summary>Apple's sample fails or the high-quality mode feels slow</summary>

Check the spoken language, system voice and speech model. Download translation languages in System Settings → General → Language & Region. Apple Intelligence availability depends on your device, settings and language pair. Try Fast for lower latency.

</details>

<details>
<summary>OpenAI cannot connect or only shows the original</summary>

Check the key, project permissions, available credit and secure WebSocket access to `api.openai.com`. If the connection fails, capture stops and existing captions remain available for export. When the speaker already uses the target language, try 双语 (Bilingual) or 原文 (Original). The language hint is inferred locally from the transcript and can be wrong for short snippets.

</details>

<details>
<summary>macOS asks for Keychain or recording access again after an update</summary>

Ad hoc signatures can change between builds. Verify the app's origin and the “Mtranslator · OpenAI” Keychain item. Enter your Mac login password only in a trusted system dialog. The app's key field accepts an API key. Revoke a compromised key in the [OpenAI console](https://platform.openai.com/api-keys).

</details>

## License

Mtranslator is source-available under a [custom noncommercial license](LICENSE).

| Use | Terms |
| --- | --- |
| Personal study, everyday personal use, nonprofit teaching and charitable activities | Free to use, modify and redistribute at no charge under the license. Keep all notices and the full license, and identify changes. |
| Internal company operations, paid projects, product or service integration, resale | Obtain a separate written license from the author and pay the agreed fee before use. |

Choose **Issues → New issue → 商业授权 / Commercial license** in this repository. Select only the general use category. The author will reply with a way to continue privately. Keep personal information, client details, quotes and contracts out of public issues. Opening an issue grants no commercial rights. OpenAI API charges are separate from the software license fee.

Issues are also welcome for bugs and suggestions. Try to reproduce problems with the sample and remove keys and private captions from screenshots.
