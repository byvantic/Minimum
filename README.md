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
  No account, no cloud, no filter. Your conversations stay on your Mac.
</p>

<p align="center">
  <a href="https://github.com/byvantic/Minimum/releases/latest"><img src="https://img.shields.io/github/v/release/byvantic/Minimum?style=flat-square&color=1C1C1E&label=version" alt="Latest version"></a>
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
curl -fsSL https://raw.githubusercontent.com/byvantic/Minimum/main/install.sh | bash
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

Download **Minimum.zip** from the [latest release](https://github.com/byvantic/Minimum/releases/latest),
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
      Every answer is worked out on your Mac. No account, no sign-in, no analytics, and your
      conversations are never uploaded.
    </td>
    <td width="50%" valign="top">
      <h3>Works offline</h3>
      Once the model is downloaded, Minimum needs no internet to answer. Use it on a plane, in the bush,
      or with Wi-Fi switched off. Going online is your call.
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
  <tr>
    <td valign="top">
      <h3>Searches the web</h3>
      Switch on the globe and Minimum can search, open pages and follow links for anything recent. You
      see it working, and it's set up to name the sites it used.
    </td>
    <td valign="top">
      <h3>Bring your own model</h3>
      Paste a Hugging Face link and Minimum runs that model instead. One model at a time, GGUF files only.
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

Some models you might choose yourself don't think before they answer. For those, the levels are hidden
and every answer comes straight away.

### Web access

The globe beside the message box lets Minimum use the web. It's on by default, Minimum remembers your
choice, and it needs no account or key.

With it on, the model decides when to go online: news, scores, weather, prices, new releases, or
anything you ask it to check. It can search, open a page, follow a link and search again, up to 12
lookups for one answer. While it works, the status reads **Searching the web** or **Reading a page**,
then goes back to **Thinking**. When it's done, the header reads *Searched the web · Thought for 12.3s*,
and Minimum asks the model to finish with a Sources line naming the sites it used.

- **Paste a link** in your question and Minimum opens it first (up to two), so the model has read
  the page before it answers. This only happens with the globe on.
- **Stop** (<kbd>Esc</kbd> or <kbd>⌘</kbd> <kbd>.</kbd>) ends a search or page download as well.
- **Switch the globe off** and nothing is searched or opened. Minimum answers from what the model
  knows.
- Small models don't always go online when they should. If you want it checked, say so, or paste the link.

What goes out when the globe is on is listed under [Privacy](#privacy).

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

Minimum itself is a small download. The first time it opens, it fetches a **Minimum 1.0** model, once,
with the live speed and time left on screen. You can pause and pick up where you left off, even after a
restart, and every file is checked against its fingerprint before Minimum uses it.

Minimum 1.0 comes in five sizes. Minimum looks at how much memory your Mac has and recommends the
largest size that leaves plenty of room for everything else you have open; you can choose another
before you download, or switch later in Settings.

| Size | Download | Recommended for | |
| --- | --- | --- | --- |
| **T** (tiny) | 1.21 GB | 8 GB Macs | Thinks before answering |
| **S** (small) | 2.63 GB | 16 GB | Thinks before answering |
| **M** (medium) | 5.49 GB | 24 GB | Thinks before answering |
| **L** (large) | 7.38 GB | 32 GB to 96 GB | Answers directly, at a set response style |
| **XL** | 35.43 GB | 128 GB or more | Thinks before answering |

You can choose the recommended size, any smaller one, or the one above it, as long as that size
takes no more than half your Mac's memory; with 48 GB or more you can choose any size. Bigger sizes
are greyed out. On an 8 GB Mac, for example, T is recommended and S can be chosen too. Minimum Voice
(60 MB) comes with the first download.

<p align="center">
  <img src="docs/screenshots/download.png" alt="Downloading the Minimum 1.0 model" width="920">
</p>

You don't need to load the model before asking. Type a question and press send: Minimum loads the
model and answers.

Rather run a different model? Choose **Use your own model** under the download button. See
[Use your own model](#use-your-own-model).

## Use your own model

Minimum 1.0 is the default, but Minimum can run another model if you'd like. It takes any model in the
**GGUF** format from [Hugging Face](https://huggingface.co).

- **At first launch**, choose **Use your own model** under the download button.
- **Any time after that**, open Settings and choose **Use a different model**.

Either way:

1. **Paste a link** and press **Find model**. A model's page (`huggingface.co/owner/model`), a link to one
   file (a `/blob/` or `/resolve/` link) or just `owner/model` all work. To pick a file by its
   rounding, add it on the end: `owner/model:Q4_K_M`.
2. **Choose a file.** Minimum lists the `.gguf` files with their sizes and, where it can, suggests a
   4-bit one that fits your Mac comfortably.
3. **Start it.** At first launch, press **Download**. In Settings, hold the button for a second to
   confirm, because it replaces the model you have.

**One model of your own at a time.** Minimum never loads two models, and a model you choose replaces
the one you have. In Settings, the new model downloads beside the current one, which keeps working
meanwhile. Once the download is complete, checked and found to run, Minimum swaps them, deletes the old
one and loads the new one. A reply that's being written finishes first, and **Cancel** keeps what has
downloaded so far. Your conversations are kept. To go back, choose **Use Minimum 1.0** in Settings and
pick a size. Sizes of Minimum 1.0 you kept downloaded switch straight away. Dictation carries on with Minimum
Voice, which is downloaded alongside your model at first launch.

### Will it fit?

A model lives in your Mac's memory while it runs, so its file size is a good guide to what it needs.
Minimum warns you about a file that takes up more than 60% of your Mac's memory and won't download one
that takes more than 85%.

| Mac memory | Warns above | Won't download above |
| --- | --- | --- |
| 8 GB | about 5 GB | about 7 GB |
| 16 GB | about 10 GB | about 15 GB |
| 24 GB | about 15 GB | about 22 GB |
| 32 GB | about 21 GB | about 29 GB |
| 64 GB | about 41 GB | about 58 GB |

Even a file that's allowed leaves less room for your other apps, so smaller is faster and safer. You
also need free disk space for the file plus about half a gigabyte spare. While you switch in Settings,
the old and new models are both on disk until the swap.

### What Minimum checks

- **Public models only.** Minimum doesn't sign in to Hugging Face, so a gated or private model is turned
  away with a plain message. Look for a copy that isn't gated.
- **One file.** A model split into several parts isn't supported yet, and image add-on files (mmproj)
  are left out of the list.
- **The right file.** The download is pinned to the version you picked and checked against its SHA-256
  fingerprint from Hugging Face. It can be paused and picked up again, like Minimum 1.0.
- **That it runs.** Before anything is replaced, Minimum checks that its engine can read the model and
  that the model has a chat format it understands. If not, the download is deleted, you're told *This
  model isn't supported yet*, and the model you had is unchanged.
- **That it keeps running.** If a model later fails to load (not enough free memory, say), a notice
  offers to switch back to Minimum 1.0.

Models that think before they answer get the [thinking levels](#thinking-levels). Models that don't think
answer straight away, and the levels are hidden. How well a model uses [web access](#web-access) depends
on the model.

**Licence.** A model you choose carries its own licence, set by whoever published it. Minimum doesn't
change it, and it isn't covered by Minimum's MIT licence. Read it on the model's Hugging Face page
before you use it.

## Settings

Open Settings with the gear at the bottom left, or press <kbd>⌘</kbd> <kbd>,</kbd>.

- **The model**: which model you're using and how much space it takes, with **Show in Finder**.
- **Model size**: switch to another size of Minimum 1.0. The recommended one for your Mac is marked, and
  you hold to confirm. Pick what happens to the size you have:
  - **Download only, switch later**: the new size downloads in the background and waits, so switching
    to it later is instant.
  - **Keep** the current size: both stay downloaded and you can switch back and forth without waiting.
  - **Delete** the current size: it's removed once the new one is in use, to free its space.

  Sizes you've downloaded are marked **Downloaded**, switch straight away and can be deleted one by one.
  **Hold to delete all models** removes every size and frees all their space.
- **Load when Minimum opens**: have the model ready the moment the app starts, or leave it off and
  it loads with your first question.
- **Use a different model**: paste a Hugging Face link and hold to switch (see
  [Use your own model](#use-your-own-model)). While you're running your own model, **Use Minimum 1.0**
  switches back to whichever size you pick.
- **Delete the model** to free its space without removing the app. Your
  conversations are kept, and Minimum offers to download the model again next time.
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
| **Memory** | 8 GB unified memory | 16 GB or more, for longer conversations alongside other apps, or a bigger model of your own |
| **macOS** | 14 Sonoma | The latest macOS |
| **Disk** | About 3 GB free | More for a larger model of your own |

<p><sub>Not sure what your Mac has? Open the Apple menu and choose <b>About This Mac</b>: it lists the chip and memory.</sub></p>

<br>

## Updates

Minimum keeps itself up to date. Once a day it checks this repository for a newer version and asks
before installing anything. Every update is signed, and Minimum refuses one whose signature doesn't
match. You can switch the daily check off in Settings, or run the install command again at any time.

## Privacy

Minimum connects to the internet for only three things:

1. **The model download**, once, the first time it opens (or after you delete the model). If you choose
   your own model, Minimum also asks Hugging Face about the link you paste, then downloads the model
   from there. It never signs in to Hugging Face.
2. **The update check**, once a day, which you can switch off in Settings.
3. **Web access**, only while the globe is on, and only for the questions you ask while it's on. The
   globe is on by default. Switch it off beside the message box and this never happens.

### What web access sends

When the model looks something up, two things leave your Mac:

- **Search words**, which the model writes itself, go to DuckDuckGo. If DuckDuckGo doesn't answer, they
  go to Bing instead.
- **Page requests** go to the sites the model opens, including any link you pasted in your question.

Nothing else is sent: not your conversation, your earlier questions or your voice. These are ordinary
web requests, so the sites at the other end see your Mac's internet address, as they would with any
browser, and a request that says it comes from Minimum. The model writes the search words from your
question, so they can include words from it. Minimum uses a private session that writes no cookies
or cache to disk, and it doesn't keep the pages or search results it reads. The answer itself
is saved in your conversation like any other.

Your conversations, your voice and the answers never leave your Mac. Here's everything Minimum keeps,
and where:

| What | Where |
| --- | --- |
| The app | `/Applications/Minimum.app` |
| The models | `~/Library/Application Support/Minimum/Models` |
| Which model you chose | `~/Library/Application Support/Minimum/Models/model.json` |
| Your conversations | `~/Library/Application Support/Minimum/conversations.json` |
| Your settings | `~/Library/Preferences/au.com.vantic.minimum.plist` |

`model.json` appears the first time you choose a model of your own, and records where on Hugging Face
it came from.

## Uninstall

Drag **Minimum** from Applications to the Bin. To remove the model and settings as well, delete the
model in Settings first, or run:

```sh
curl -fsSL https://raw.githubusercontent.com/byvantic/Minimum/main/uninstall.sh | bash
```

Your conversations are kept unless you add `--all`:

```sh
curl -fsSL https://raw.githubusercontent.com/byvantic/Minimum/main/uninstall.sh | bash -s -- --all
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
Not your conversations. The model runs on your Mac, and Minimum has no server to send them to. The one
exception is web access: while the globe is on, the search words the model writes go to DuckDuckGo (or
Bing, if DuckDuckGo doesn't answer), and the pages it opens are requested from those sites. Nothing else
goes with them. Switch the globe off, or switch off Wi-Fi once the model has downloaded, and nothing you
type leaves your Mac. <a href="#what-web-access-sends">Here's exactly what is sent.</a>
</details>

<details>
<summary><b>Does Minimum use the internet?</b></summary>
<br>
Only for three things: the model download, the daily update check, and web searches and pages when the
globe is on. The answers are always worked out on your Mac. With the globe off, Minimum works the same
with Wi-Fi switched off once the model has downloaded.
</details>

<details>
<summary><b>Can Minimum look things up online?</b></summary>
<br>
Yes, with the globe on. It can search the web, open pages and follow links, and the status shows
<b>Searching the web</b> while it does. It decides for itself when to go online, and small models don't
always do it when they should. If you want something checked, say so, or paste the link and Minimum
will open the page for you. See <a href="#web-access">Web access</a>.
</details>

<details>
<summary><b>Can I use my own model?</b></summary>
<br>
Yes. Paste a Hugging Face link under <b>Use your own model</b> at first launch, or in Settings under
<b>Use a different model</b>. It has to be a public model in a single GGUF file. Minimum keeps one
model of your own at a time: choosing another replaces the one you have, and you can switch back to
Minimum 1.0 in Settings. Sizes of Minimum 1.0 can be kept side by side. A model you choose carries its own licence. See
<a href="#use-your-own-model">Use your own model</a>.
</details>

<details>
<summary><b>Why does it need Apple silicon and 8 GB of memory?</b></summary>
<br>
Minimum 1.0 runs on the GPU built into M-series chips, which shares the Mac's unified memory. Its
smaller sizes (T is 1.2 GB, S 2.6 GB) leave an 8 GB Mac room for the conversation and your other apps;
the bigger sizes need more memory, as in the table under <a href="#first-launch">First launch</a>. Intel Macs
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
Yes. Open Settings and hold <b>Delete model</b>. That frees the model's space (2.63 GB for Minimum 1.0 S)
and keeps your conversations. Minimum offers to download it again when you next need it.
</details>

<details>
<summary><b>Which models are Minimum 1.0?</b></summary>
<br>
Five open models: T is built on Qwen3.5 2B, S on Qwen3.5 4B, M on Qwen3.5 9B, L on Gemma 4 12B and XL
on Qwen4 35B-A3B. See <a href="#built-with">Built with</a> for exactly which ones, who made them and
their licences.
</details>

<details>
<summary><b>How do I report a problem?</b></summary>
<br>
<a href="https://github.com/byvantic/Minimum/issues/new">Open an issue</a> with your Mac's chip, memory,
macOS version and what happened. Please don't paste private conversations.
</details>

<br>

## Build from source

You need a Mac with Apple silicon, **Xcode** (with its command line tools), **CMake** and **Node.js**.

```sh
git clone https://github.com/byvantic/Minimum.git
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
| `Sources/Minimum` | The Mac app: window, model download and switching, web access, updates, settings (Swift, AppKit) |
| `Sources/CEngine` | The engine that runs the model and dictation on your Mac (C++) |
| `ui` | The interface (React, TypeScript, Tailwind), shown inside the app |
| `scripts` | Build, sign and release scripts |
| `install.sh`, `uninstall.sh` | The one-line installer and uninstaller |

</details>

<br>

## Built with

### The models

Minimum 1.0's five sizes and Minimum Voice are open models, downloaded from their original publishers
(only the size you choose) and renamed on your Mac. Minimum doesn't change them.

| In Minimum | Model | Licence |
| --- | --- | --- |
| **Minimum 1.0 T** | [Huihui Qwen3.5 2B Abliterated](https://huggingface.co/huihui-ai/Huihui-Qwen3.5-2B-abliterated) by huihui-ai, an abliterated version of [Qwen3.5 2B](https://huggingface.co/Qwen/Qwen3.5-2B) by Qwen. Minimum uses the 4-bit `Q4_K_S` [GGUF build by mradermacher](https://huggingface.co/mradermacher/Huihui-Qwen3.5-2B-abliterated-GGUF). | Apache 2.0 |
| **Minimum 1.0 S** | [DeepSeek V4 Pro Qwen3.5 4B Uncensored (Heretic)](https://huggingface.co/xtools-at/DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic) by xtools-at, a decensored version of [Jackrong's DeepSeek V4 Pro distillation](https://huggingface.co/Jackrong/DeepSeek-V4-Pro-Qwen3.5-4B) of Qwen3.5 4B. Minimum uses the 4-bit `Q4_K_S` [GGUF build by mradermacher](https://huggingface.co/mradermacher/DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic-GGUF). | Apache 2.0 |
| **Minimum 1.0 M** | [DeepSeek V4 Pro Qwen3.5 9B Uncensored (Heretic)](https://huggingface.co/xtools-at/DeepSeek-V4-Pro-Qwen3.5-9B-UNCENSORED-heretic) by xtools-at, a decensored version of [Jackrong's DeepSeek V4 Pro distillation](https://huggingface.co/Jackrong/DeepSeek-V4-Pro-Qwen3.5-9B) of Qwen3.5 9B. Minimum uses the 4-bit `Q4_K_S` [GGUF build by mradermacher](https://huggingface.co/mradermacher/DeepSeek-V4-Pro-Qwen3.5-9B-UNCENSORED-heretic-GGUF). | Apache 2.0 |
| **Minimum 1.0 L** | [Gemma4 12B QAT Uncensored (Balanced)](https://huggingface.co/HauhauCS/Gemma4-12B-QAT-Uncensored-HauhauCS-Balanced) by HauhauCS, an uncensored version of [Gemma 4 12B IT](https://huggingface.co/google/gemma-4-12B-it) by Google. Minimum uses HauhauCS's 4-bit `Q4_K_M` GGUF build. | Gemma, as its publisher lists it (Google's Gemma 4 is Apache 2.0) |
| **Minimum 1.0 XL** | [Qwen4 35B-A3B Uncensored](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF) by AtomicChat, an uncensored version of [Qwen4 35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) by Qwen. Minimum uses AtomicChat's 4-bit `IQ4_XS` GGUF build, published in two parts. | Apache 2.0 |
| **Minimum Voice** | [Whisper base.en](https://github.com/openai/whisper) by OpenAI, in the 5-bit `q5_1` [ggml build](https://huggingface.co/ggerganov/whisper.cpp) from whisper.cpp. | MIT |

Each file is pinned to an exact version and checked against its SHA-256 fingerprint before Minimum
uses it ([`ModelStore.swift`](Sources/Minimum/ModelStore.swift)).

### The software

[llama.cpp](https://github.com/ggml-org/llama.cpp) and [whisper.cpp](https://github.com/ggml-org/whisper.cpp)
run the models, [Sparkle](https://sparkle-project.org) handles updates, and the interface uses
components from [React Bits](https://reactbits.dev). Their licences are in
[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt).

Web access reads search results from [DuckDuckGo](https://duckduckgo.com), or from Bing if DuckDuckGo
doesn't answer. No code from either is included, and Minimum isn't affiliated with them.

## Licence

Minimum is released under the [MIT licence](LICENSE). Copyright © 2026 Vantic.

The models aren't part of this repository or the app download. They are covered by their own
licences, listed above. A model you choose yourself keeps the licence its publisher gave it.

<br>

<p align="center">
  <img src="docs/brand/icon.png" alt="" width="48"><br>
  <sub>Made by <a href="https://vantic.com.au">Vantic</a> in Australia.</sub>
</p>
