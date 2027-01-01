# Luthier

English · [中文](README.zh.md)

An offline, open-source book reader for Mac, iPad, and iPhone, built for learning a language through reading. Tap words to look them up in place, track familiarity across books, and sync via iCloud Drive—no account, no server, no subscription.

**[Download](https://github.com/Xiao-La/Luthier/releases/latest)** · [Install](#install) · [Build](#build) · macOS 15 / iOS 18 / iPadOS 18+

![A page of Alice in Wonderland with a word looked up](docs/paper.jpg)

| Night theme | Book word list by frequency |
|---|---|
| ![The same page in the Night theme](docs/night.jpg) | ![A list of words with how often each occurs](docs/words.jpg) |

## Features

- **Reading-first layout:** Opens DRM-free EPUBs, plain text, and pasted text with pagination, automatic two-column layout on wide windows, and four themes (Paper, White, Night, Black) that can follow system appearance.
- **Multi-language support:** Auto-detects book language, keeping each language's vocabulary, dictionaries, and voice separate. Handles word segmentation for Chinese, Japanese, and Thai; RTL layout for Arabic and Hebrew; and pinyin, kana, or transcriptions where useful.
- **Offline dictionaries:** Ships with an offline English dictionary (Chinese and English definitions with examples), automatically includes Apple's system dictionaries, and supports free in-app downloads for English (explained in languages other than Chinese), German, Spanish, French, Italian, Japanese, Korean, Dutch, Portuguese, Russian, and Chinese where available. Also supports Wiktionary, custom websites, and `.dictionary` files.
- **Smart vocabulary tracking:** Estimate your starting level so common words begin as known. Inflections are linked automatically, and each book provides a frequency-sorted list of unknown words.
- **Study tools:** Recall a chapter’s words in the sentences you met them in, attach web images to words, use read-aloud, sentence translation, highlights, bookmarks, search, table of contents, reading time, and streaks.
- **Local-first sync & portability:** Syncs books, progress, words, images, highlights, and settings across devices through a shared folder (such as iCloud Drive, enabled in Settings → Library). Exports to Anki (with sentences and images) or CSV, and imports books, words, images, and dictionaries from [Lute](https://github.com/LuteOrg/lute-v3). Words and book texts can be exported back to Lute.

## Install

### macOS

Requires macOS 15 or later. Download the `.dmg` from [Releases](https://github.com/Xiao-La/Luthier/releases/latest), open it, and drag Luthier to Applications.

Because the app is not notarized by Apple, macOS will block it on first launch. Open **System Settings → Privacy & Security** and click **Open Anyway**.

### iPhone and iPad

Requires iOS or iPadOS 18+. Since Luthier is not on the App Store, install it using your own Apple ID:

- **AltStore or SideStore:** Add this source once, and install Luthier from it. New versions then show up there, ready to update.

  ```
  https://raw.githubusercontent.com/Xiao-La/Luthier/main/altstore.json
  ```
- **Other sideloading tools:** Sign and install the `.ipa` from [Releases](https://github.com/Xiao-La/Luthier/releases/latest). To update, install the new one over the old one. Deleting the app first also deletes everything that hasn’t been synced.
- **Build with Xcode:** Open `iOS/Luthier.xcodeproj`, select your Apple ID under **Signing & Capabilities**, change the bundle identifier if needed, and run on your device.

Free Apple ID signatures expire after seven days. `Scripts/renew.sh` can renew them automatically from your Mac over Wi-Fi:

```bash
Scripts/renew.sh setup TEAM DEVICE...
```

While the Mac is awake, it checks hourly and re-signs roughly every three days when the device is reachable and Luthier is not open. See the header comments in `Scripts/renew.sh` for details.

*Touch controls:* tap a word to look it up, press and drag for phrases, and swipe or tap the margins to turn pages.

## Build

Building for macOS requires only Apple's Command Line Tools; Xcode is needed for the iOS/iPadOS `.ipa`.

```bash
Scripts/build.sh      # build/Luthier.app for this Mac
Scripts/release.sh    # Universal .dmg (Apple silicon + Intel)
Scripts/ipa.sh        # Unsigned .ipa for iOS/iPadOS (requires Xcode)
Scripts/test.sh       # Run tests (optional: LUTE_DB, EPUB, LANGS env vars)
```

`Scripts/touch.sh` builds the iOS/iPadOS interface as a Mac app for quick testing.

### Project layout

- `Sources/LuthierCore` — library, vocabulary, languages, dictionaries, and Lute import (UI-free)
- `Sources/Luthier` — SwiftUI interface for all platforms, with AppKit/UIKit page rendering (`PageCanvas.swift`)
- `iOS` — Xcode project, icon, and iOS/iPadOS configuration
- `Scripts/dictionary.py` — builds `Resources/dictionary.db` from open-learner-dict and ECDICT

## Data & Privacy

On the Mac, all local data is stored in `~/Library/Application Support/Luthier/library.db`, with rolling backups for the last five days of use. There is no account and no telemetry.

When folder sync is enabled, each device writes its own change file to the chosen folder alongside books and images; conflicts are resolved by latest timestamp. Themes, dictionary choices, and most other settings are synced too. Text size, margins, columns, voices, and downloaded dictionaries stay separate on each device.

Once a day, Luthier asks GitHub for the number of the newest version; this can be turned off in Settings. All other network requests happen only when you trigger them:
- **Online lookups / images:** sends the selected term to the active tab's service (Wiktionary, Youdao, Bing Images with Openverse fallback (the Pictures tab also asks Youdao for English words), or a custom website you added).
- **Translation:** sentences go to Youdao by default when you read English with Chinese explanations; otherwise they are translated on-device by the system.
- **Dictionary downloads:** fetched from GitHub.

*Note:* Bing Images and Youdao rely on unofficial endpoints and may break over time.

## Credits

- [open-learner-dict](https://github.com/greypapl/open-learner-dict) (CC BY-SA 4.0) and [ECDICT](https://github.com/skywind3000/ECDICT) (MIT) — built-in English dictionary (see `Resources/Notices.txt`)
- [Lucerna Lexicon](https://github.com/LucernaRead/lexicon) — downloadable offline dictionaries
- [Wiktionary](https://en.wiktionary.org) (CC BY-SA) — online lookups
- [Lute](https://github.com/LuteOrg/lute-v3) — inspiration for the read-and-track workflow and name (no shared code)
- *Alice's Adventures in Wonderland* — bundled sample book (public domain)

## License

Source code is licensed under the [MIT License](LICENSE). Bundled and downloadable dictionaries retain their respective licenses (`Resources/dictionary.db` is CC BY-SA 4.0; see `Resources/Notices.txt`).
