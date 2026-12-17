<p align="center">
  <img src="docs/brand/icon.png" alt="" width="104">
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/lockup-lightgray.svg">
    <img src="docs/brand/lockup-charcoal.svg" alt="Minimum" height="48">
  </picture>
</p>

<h3 align="center">Unrestricted local AI for your Mac.</h3>

<p align="center">
  No account, no cloud, no filter. Everything you ask stays on your Mac.
</p>

<p align="center">
  <a href="https://github.com/vanticstudio/minimum/releases/latest"><img src="https://img.shields.io/github/v/release/vanticstudio/minimum?style=flat-square&color=1C1C1E&label=version" alt="Latest version"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-1C1C1E?style=flat-square" alt="macOS 14 or newer">
  <img src="https://img.shields.io/badge/Apple%20silicon-M1%20or%20newer-1C1C1E?style=flat-square" alt="Apple silicon, M1 or newer">
  <img src="https://img.shields.io/badge/memory-8%20GB%2B-1C1C1E?style=flat-square" alt="8 GB of unified memory or more">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-1C1C1E?style=flat-square" alt="MIT licence"></a>
  <img src="https://img.shields.io/badge/price-free-1C1C1E?style=flat-square" alt="Free">
</p>

<p align="center">
  <a href="#install"><b>Install</b></a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#requirements">Requirements</a> &nbsp;·&nbsp;
  <a href="#privacy">Privacy</a> &nbsp;·&nbsp;
  <a href="#questions">Questions</a> &nbsp;·&nbsp;
  <a href="#build-from-source">Build from source</a>
</p>

<br>

<p align="center">
  <img src="docs/screenshots/welcome.png" alt="Minimum, ready for a question" width="920">
</p>

<br>

## Install

Open **Terminal** (press <kbd>⌘</kbd> <kbd>Space</kbd>, type *Terminal*, press <kbd>Return</kbd>) and paste:

```sh
curl -fsSL https://raw.githubusercontent.com/vanticstudio/minimum/main/install.sh | bash
```

That's it. The installer:

1. checks your Mac is Apple silicon with at least 8 GB of memory,
2. downloads the latest release and checks its fingerprint and code signature,
3. puts **Minimum** in your Applications folder, where Launchpad and Spotlight find it,
4. and opens it.

Run the same command again at any time to reinstall or get the newest version.

<details>
<summary><b>Rather download it yourself?</b></summary>
<br>

Download **Minimum.zip** from the [latest release](https://github.com/vanticstudio/minimum/releases/latest),
open it, and drag **Minimum** into Applications. If macOS says it can't check the app, open
**System Settings → Privacy & Security**, scroll down, and choose **Open Anyway**. You only need to do
that once.

</details>

<br>

## Features

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>Private by design</h3>
      Every answer is worked out on your Mac. No account, no sign-in, no analytics, and no server
      ever sees what you type.
    </td>
    <td width="50%" valign="top">
      <h3>Works offline</h3>
      Once the model is downloaded, Minimum needs no internet at all. Use it on a plane, in the bush,
      or with Wi-Fi switched off.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Fast</h3>
      Answers stream in as they're written, at dozens of words a second, using the GPU in your
      Mac's chip.
    </td>
    <td valign="top">
      <h3>Talk instead of type</h3>
      Press the mic and speak. Dictation runs on your Mac too, so your voice is never uploaded.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Makes files</h3>
      Ask for a script, a note or a spreadsheet and it arrives in a block you can copy, or save
      straight to a file.
    </td>
    <td valign="top">
      <h3>Thinks when it should</h3>
      Choose how much reasoning goes into each answer, from an instant reply to a careful, thorough one.
    </td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/chat.png" alt="A conversation in Minimum" width="920">
</p>

### Thinking levels

Pick a level next to the send button. You can change it for every message.

| Level | What it does | Best for |
| --- | --- | --- |
| **Instant** | Answers straight away, without thinking first. | Quick facts, rewording, short replies |
| **Balanced** | Thinks for a moment, usually a second or two, then answers. *The default.* | Almost everything |
| **Ultra** | Thinks for as long as the question needs. | Maths, code, tricky reasoning |

### Keyboard

| Keys | Action |
| --- | --- |
| <kbd>Return</kbd> | Send |
| <kbd>Shift</kbd> <kbd>Return</kbd> | New line |
| <kbd>Esc</kbd> | Stop a reply, or cancel dictation |
| <kbd>⌘</kbd> <kbd>.</kbd> | Stop a reply |
| <kbd>⌘</kbd> <kbd>N</kbd> | New conversation |
| <kbd>⌘</kbd> <kbd>,</kbd> | Settings |

<br>

## First launch

Minimum itself is a small download. The first time it opens, it fetches the **Minimum 1.0** model,
once: 2.69 GB, with the live speed and time left on screen. You can pause and pick up where you left
off, even after a restart, and every file is checked against its fingerprint before Minimum uses it.

<p align="center">
  <img src="docs/screenshots/download.png" alt="Downloading the Minimum 1.0 model" width="920">
</p>

You don't need to load the model before asking. Type a question and press send: Minimum loads the
model and answers.

## Settings

Open Settings with the gear at the bottom left, or press <kbd>⌘</kbd> <kbd>,</kbd>.

- **Load when Minimum opens**: have the model ready the moment the app starts, or leave it off and
  it loads with your first question.
- **Delete the model** to free 2.69 GB without removing the app. Your conversations are kept, and
  Minimum offers to download the model again next time.
- **Updates**: check now, or let Minimum check once a day.

<p align="center">
  <img src="docs/screenshots/settings.png" alt="Minimum settings" width="920">
</p>

<br>

## Requirements

Minimum is designed for **Macs with Apple silicon**: every M-series chip from **M1** upwards, with at
least **8 GB of unified memory**. It runs the model on the chip's GPU and keeps it in unified memory,
which is what makes it fast. Intel Macs are not supported.

| | Minimum | Recommended |
| --- | --- | --- |
| **Chip** | Apple M1 | Any newer M-series chip (M2, M3, M4 and later, any variant) |
| **Memory** | 8 GB unified memory | 16 GB or more, for longer conversations alongside other apps |
| **macOS** | 14 Sonoma | The latest macOS |
| **Disk** | About 3 GB free | |

<p><sub>Not sure what your Mac has? Open the Apple menu and choose <b>About This Mac</b>: it lists the chip and memory.</sub></p>

<br>

## Updates

Minimum keeps itself up to date. Once a day it checks this repository for a newer version and asks
before installing anything. Every update is signed, and Minimum refuses one whose signature doesn't
match. You can switch the daily check off in Settings, or run the install command again at any time.

## Privacy

Minimum connects to the internet for only two things:

1. **The model download**, once, the first time it opens (or after you delete the model).
2. **The update check**, once a day, which you can switch off in Settings.

Your conversations, your voice and the answers never leave your Mac. Here's everything Minimum keeps,
and where:

| What | Where |
| --- | --- |
| The app | `/Applications/Minimum.app` |
| The model | `~/Library/Application Support/Minimum/Models` |
| Your conversations | `~/Library/Application Support/Minimum/conversations.json` |
| Your settings | `~/Library/Preferences/au.com.vantic.minimum.plist` |

## Uninstall

Drag **Minimum** from Applications to the Bin. To remove the model and settings as well, delete the
model in Settings first, or run:

```sh
curl -fsSL https://raw.githubusercontent.com/vanticstudio/minimum/main/uninstall.sh | bash
```

Your conversations are kept unless you add `--all`:

```sh
curl -fsSL https://raw.githubusercontent.com/vanticstudio/minimum/main/uninstall.sh | bash -s -- --all
```

<br>

## Questions

<details>
<summary><b>Is it really free?</b></summary>
<br>
Yes. No subscription, no trial, no ads, no account. The source is open under the MIT licence.
</details>

<details>
<summary><b>Does anything I type get sent anywhere?</b></summary>
<br>
No. The model runs on your Mac, and Minimum has no server to send anything to. Switch off Wi-Fi after
the model has downloaded and it keeps working exactly the same.
</details>

<details>
<summary><b>Why does it need Apple silicon and 8 GB of memory?</b></summary>
<br>
The model is about 2.7 GB and runs on the GPU built into M-series chips, which shares the Mac's
unified memory. 8 GB leaves room for the model, the conversation and your other apps. Intel Macs
don't have that GPU and memory design, so Minimum doesn't run on them.
</details>

<details>
<summary><b>The first answer takes a moment. Is that normal?</b></summary>
<br>
If the model isn't loaded yet, your first question loads it, which takes a few seconds. After that,
answers start almost straight away. Turn on <b>Load when Minimum opens</b> in Settings to have it ready
from the start.
</details>

<details>
<summary><b>Can I free up space without uninstalling?</b></summary>
<br>
Yes. Open Settings and hold <b>Delete model</b>. That frees 2.69 GB and keeps your conversations.
Minimum offers to download it again when you next need it.
</details>

<details>
<summary><b>Which model is Minimum 1.0?</b></summary>
<br>
An open 4-billion-parameter reasoning model built on Qwen3.5 4B. See <a href="#built-with">Built with</a>
for exactly which one, who made it and its licence.
</details>

<details>
<summary><b>How do I report a problem?</b></summary>
<br>
<a href="https://github.com/vanticstudio/minimum/issues/new">Open an issue</a> with your Mac's chip, memory,
macOS version and what happened. Please don't paste private conversations.
</details>

<br>

## Build from source

You need a Mac with Apple silicon, **Xcode** (with its command line tools), **CMake** and **Node.js**.

```sh
git clone https://github.com/vanticstudio/minimum.git
cd minimum
scripts/build-engines.sh   # fetches and builds llama.cpp and whisper.cpp, pinned versions
scripts/build-app.sh       # builds the interface and the app
open ~/Library/Developer/Minimum/dist/Minimum.app
```

<details>
<summary><b>What's in the repository</b></summary>
<br>

| Path | What it is |
| --- | --- |
| `Sources/Minimum` | The Mac app: window, model download, updates, settings (Swift, AppKit) |
| `Sources/CEngine` | The engine that runs the model and dictation on your Mac (C++) |
| `ui` | The interface (React, TypeScript, Tailwind), shown inside the app |
| `scripts` | Build, sign and release scripts |
| `install.sh`, `uninstall.sh` | The one-line installer and uninstaller |

</details>

<br>

## Built with

### The models

Minimum 1.0 and Minimum Voice are open models, downloaded from their original publishers on first
launch and renamed on your Mac. Minimum doesn't change them.

| In Minimum | Model | Licence |
| --- | --- | --- |
| **Minimum 1.0** | [DeepSeek V4 Pro Qwen3.5 4B Uncensored (Heretic)](https://huggingface.co/xtools-at/DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic) by xtools-at, a decensored version of [Jackrong's DeepSeek V4 Pro distillation](https://huggingface.co/Jackrong/DeepSeek-V4-Pro-Qwen3.5-4B) of Qwen3.5 4B. Minimum uses the 4-bit `Q4_K_S` [GGUF build by mradermacher](https://huggingface.co/mradermacher/DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic-GGUF). | Apache 2.0 |
| **Minimum Voice** | [Whisper base.en](https://github.com/openai/whisper) by OpenAI, in the 5-bit `q5_1` [ggml build](https://huggingface.co/ggerganov/whisper.cpp) from whisper.cpp. | MIT |

Each file is pinned to an exact version and checked against its SHA-256 fingerprint before Minimum
uses it ([`ModelStore.swift`](Sources/Minimum/ModelStore.swift)).

### The software

[llama.cpp](https://github.com/ggml-org/llama.cpp) and [whisper.cpp](https://github.com/ggml-org/whisper.cpp)
run the models, [Sparkle](https://sparkle-project.org) handles updates, and the interface uses
components from [React Bits](https://reactbits.dev). Their licences are in
[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt).

## Licence

Minimum is released under the [MIT licence](LICENSE). Copyright © 2026 Vantic.

The models aren't part of this repository or the app download. They are covered by their own
licences, listed above.

<br>

<p align="center">
  <img src="docs/brand/icon.png" alt="" width="48"><br>
  <sub>Made by <a href="https://vantic.com.au">Vantic</a> in Australia.</sub>
</p>
