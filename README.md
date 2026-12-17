<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/lockup-lightgray.svg">
    <img src="docs/brand/lockup-charcoal.svg" alt="Minimum" height="56">
  </picture>
</p>

<p align="center"><b>Unrestricted local AI for your Mac.</b><br>
No account, no cloud, no filter. Everything you ask stays on your Mac.</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-1C1C1E?style=flat-square" alt="macOS 14 or newer">
  <img src="https://img.shields.io/badge/Apple%20silicon-M1%20or%20newer-1C1C1E?style=flat-square" alt="Apple silicon, M1 or newer">
  <img src="https://img.shields.io/badge/memory-8%20GB%2B-1C1C1E?style=flat-square" alt="8 GB of unified memory or more">
  <img src="https://img.shields.io/badge/price-free-1C1C1E?style=flat-square" alt="Free">
</p>

<br>

## Install

Paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/vanticstudio/minimum/main/install.sh | bash
```

It downloads the latest release, checks its fingerprint and code signature, installs Minimum in your
Applications folder and opens it. Minimum then shows up in Launchpad and Spotlight like any other app.

<br>

<p align="center">
  <img src="docs/screenshots/welcome.png" alt="Minimum, ready for a question" width="900">
</p>

## What it is

Minimum is a chat app with a capable language model, **Minimum 1.0**, that runs entirely on your Mac.

- **Private by design.** Your questions are answered on your Mac. There is no account, no sign-in,
  no analytics, and no server that ever sees what you type.
- **Works offline.** Once the model is downloaded, Minimum needs no internet connection at all.
- **Fast.** Answers stream in as they're written, at dozens of words a second on Apple silicon.
- **Talk instead of type.** Dictation runs on your Mac too. Your voice is never uploaded.
- **Makes files.** Ask for a script, a note or a CSV and it arrives in a block you can copy or save
  as a file.
- **Thinks when it should.** Choose how much reasoning goes into an answer, from quick to thorough.
- **Your conversations stay yours.** They are saved on your Mac, and you can delete them all with a hold.

<p align="center">
  <img src="docs/screenshots/chat.png" alt="A conversation in Minimum" width="900">
</p>

## First launch

Minimum is a small download (about 6 MB). The first time it opens, it downloads the Minimum 1.0
model once: 2.69 GB, with live speed and time left. You can pause and resume, even across restarts,
and every file is checked against its fingerprint before Minimum will use it.

<p align="center">
  <img src="docs/screenshots/download.png" alt="Downloading the Minimum 1.0 model" width="900">
</p>

## Settings

Open Settings with the gear at the bottom left, or press <kbd>⌘</kbd> <kbd>,</kbd>.

- **Load when Minimum opens**, or leave it off and the model loads with your first question.
- **Delete the model** to free 2.69 GB without removing the app. Your conversations are kept, and
  Minimum offers to download the model again next time.
- **Updates**: check now, or let Minimum check once a day.

<p align="center">
  <img src="docs/screenshots/settings.png" alt="Minimum settings" width="900">
</p>

## Requirements

Minimum is designed for Macs with Apple silicon: every M-series chip from M1 upwards, with at least
8 GB of unified memory. It runs the model on the chip's GPU and keeps it in unified memory, so Intel
Macs are not supported.

| | |
| --- | --- |
| Mac | Apple silicon, M1 or newer (M1, M2, M3, M4 and later, any variant) |
| Memory | 8 GB of unified memory or more |
| macOS | 14 Sonoma or newer |
| Disk | About 3 GB free for the model |

## Updates

Minimum updates itself. Once a day it checks a small file in this repository for a newer version and
asks before installing anything. Every update is signed, and Minimum refuses one that doesn't match
the signature. You can switch the daily check off in Settings, or run the install command again at
any time to get the latest version.

## Privacy

Minimum connects to the internet for only two things:

1. **The model download**, once, the first time it opens (or after you delete the model).
2. **The update check**, once a day, which you can switch off in Settings.

Your conversations, your voice and the answers never leave your Mac.

## Uninstall

Drag **Minimum** from Applications to the Bin. To delete the model and settings too, either delete the
model in Settings first, or run:

```sh
curl -fsSL https://raw.githubusercontent.com/vanticstudio/minimum/main/uninstall.sh | bash
```

Your conversations are kept unless you add `--all`:

```sh
curl -fsSL https://raw.githubusercontent.com/vanticstudio/minimum/main/uninstall.sh | bash -s -- --all
```

## Built with

[llama.cpp](https://github.com/ggml-org/llama.cpp) and [whisper.cpp](https://github.com/ggml-org/whisper.cpp)
run the model and dictation, [Sparkle](https://sparkle-project.org) handles updates, and the interface
uses components from [React Bits](https://reactbits.dev).

<br>

<p align="center">
  <img src="docs/brand/icon.png" alt="" width="64"><br>
  <sub>Made by <a href="https://vantic.com.au">Vantic</a> in Australia.</sub>
</p>
