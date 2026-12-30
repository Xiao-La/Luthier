# Luthier

Read books in the language you are learning, on Mac, iPad and iPhone. Tap a word to see what it means, note how well you know it, and watch the highlights thin out as you read on. Free, no account, works offline.

**[Download](https://github.com/Xiao-La/Luthier/releases/latest)** · [How to install](#install) · macOS 15, iOS 18 or iPadOS 18 and later

![A page of Alice in Wonderland with a word looked up](docs/paper.jpg)

| At night | The words of a book, most frequent first |
|---|---|
| ![The same page in the Night theme](docs/night.jpg) | ![A list of words with how often each occurs](docs/words.jpg) |

## What it does

- **Reads EPUB and text files**, or text you paste. Pages turn; type size, line spacing and margins follow the size of the window, and wide windows get two columns.
- **Four themes**: Paper, White, Night and Black. They can follow the system's light and dark appearance.
- **Works for many languages.** The language of a book is recognised when you add it. Each language has its own words, dictionaries and voice. Chinese, Japanese and Thai are split into words, Arabic and Hebrew run from right to left, and pinyin, kana or a transcription is shown where it helps.
- **Dictionaries without setup.** English comes with an offline dictionary, explained in Chinese and English, with example sentences. For English, German, Spanish, French, Italian, Japanese, Korean, Dutch, Portuguese, Russian and Chinese, one in your own language is a free download of a few megabytes, where it exists; everything else can be looked up in Wiktionary. Anything installed in Apple's Dictionary app shows up by itself, and you can add websites or `.dictionary` files.
- **Starts at your level.** Say roughly how much of the language you know, and easy words are marked as known from the start.
- **The words of a book**, new ones included, with how often each occurs, so you can learn the frequent ones first.
- **Pictures for words.** Search the web for a picture and attach it to the word; it appears when you point at the word later.
- **Bookmarks, highlights, search, contents, read aloud, sentence translation**, reading time and streaks.
- **Sync between Mac, iPad and iPhone**: books, your place in them, words, pictures and highlights, through a folder in iCloud Drive or another shared folder. Turn it on in Settings, Library.
- **Export** to Anki (with example sentences and pictures) or a spreadsheet.
- **Import from [Lute](https://github.com/LuteOrg/lute-v3)**: books, words, pictures and dictionaries.

## Install

Needs macOS 15 or later. Download the `.dmg` from [Releases](https://github.com/Xiao-La/Luthier/releases/latest), open it and drag Luthier to Applications.

The app isn't notarized by Apple, so the first time macOS refuses to open it. Go to System Settings, Privacy & Security, and choose Open Anyway.

### iPhone and iPad

Needs iOS or iPadOS 18. Apple allows no direct downloads here, so there are two ways:

- Sign and install the `.ipa` from [Releases](https://github.com/Xiao-La/Luthier/releases/latest) with a sideloading tool of your choice and your own Apple ID.
- With Xcode, open `iOS/Luthier.xcodeproj`, choose your Apple ID under Signing & Capabilities (a free one works, for seven days at a time), change the bundle identifier if Xcode says it is taken, and run it on your device.

With a free Apple ID, the app stops opening after seven days until it is signed again. `Scripts/renew.sh` can do that from the Mac by itself, over Wi-Fi:

    Scripts/renew.sh setup TEAM DEVICE...

It checks every hour while the Mac is awake, and renews about three days after the last time, when the device is in reach and Luthier isn't open on it. The top of the script explains the rest.

Tap a word to look it up, hold and drag for several, and swipe or tap beside the text to turn the page.

## Build

    Scripts/build.sh      # build/Luthier.app, for this Mac
    Scripts/release.sh    # build/Luthier-<version>.dmg, for Apple silicon and Intel
    Scripts/ipa.sh        # build/Luthier-<version>.ipa, for iPhone and iPad, not signed; needs Xcode
    Scripts/test.sh

For the Mac, Apple's command line tools are enough; Xcode isn't needed. `Scripts/touch.sh` even compiles the iPhone and iPad interface as a Mac app to try it. `LUTE_DB`, `EPUB` and `LANGS` can point `test.sh` to real files for more checks.

- `Sources/LuthierCore`: library, words, languages, import, dictionaries. No interface code.
- `Sources/Luthier`: the interface, in SwiftUI, for all devices. The page itself (`PageCanvas.swift`) has an AppKit and a UIKit version.
- `iOS`: the Xcode project, icon and settings for iPhone and iPad.
- `Scripts/dictionary.py`: makes `Resources/dictionary.db` from open-learner-dict and ECDICT.

## Your data

Everything is in `~/Library/Application Support/Luthier/library.db`, with a copy for each of the last five days it was used. There is no account and nothing is collected.

With sync on, each device writes its own file to the folder you chose and reads those of the others, and books and pictures are kept there too. If the same thing was changed on two devices, the later change counts. Themes, dictionaries and other settings are not synced.

Looking something up online sends that word to the service whose tab is open: Wiktionary, Youdao, Bing Images (Openverse if Bing gives nothing) or a website you added. Dictionaries are downloaded from GitHub. Youdao also receives sentences you translate with it; otherwise macOS translates them on the Mac. Bing Images and Youdao have no official interface for this, so they may stop working.

## Credits

- [open-learner-dict](https://github.com/greypapl/open-learner-dict) (CC BY-SA 4.0) and [ECDICT](https://github.com/skywind3000/ECDICT) (MIT) make up the built-in dictionary. See `Resources/Notices.txt`.
- [Lucerna Lexicon](https://github.com/LucernaRead/lexicon) (from Wiktionary and others, CC BY-SA 4.0 and other free licences) provides the dictionaries to download.
- [Wiktionary](https://en.wiktionary.org) entries are under CC BY-SA.
- [Lute](https://github.com/LuteOrg/lute-v3) gave the way of learning by reading and many ideas. Luthier shares no code with it.
- *Alice's Adventures in Wonderland*, the sample book, is in the public domain.

## License

The code is under the [MIT License](LICENSE). The dictionaries keep their own licences: the built-in `Resources/dictionary.db` is under CC BY-SA 4.0, and `Resources/Notices.txt` lists the rest.
