# Luthier

A native Mac app for reading books in the language you are learning. Click a word to look it up, note how well you know it, and watch the highlights thin out as you read on.

![A page with a word looked up](docs/paper.jpg)
![The same book at night](docs/night.jpg)

## What it does

- **Reads EPUB and text files**, or text you paste. Pages turn; type size, line spacing and margins follow the size of the window, and wide windows get two columns.
- **Four themes**: Paper, White, Night and Black. They can follow the system's light and dark appearance.
- **Works for many languages.** The language of a book is recognised when you add it. Each language has its own words, dictionaries and voice. Chinese, Japanese and Thai are split into words, Arabic and Hebrew run from right to left, and pinyin, kana or a transcription is shown where it helps.
- **Dictionaries without setup.** English comes with an offline dictionary (explained in Chinese and English); other languages use Wiktionary. Anything installed in Apple's Dictionary app shows up by itself, and you can add websites or `.dictionary` files.
- **Pictures for words.** Search the web for a picture and attach it to the word; it appears when you point at the word later.
- **Bookmarks, highlights, search, contents, read aloud, sentence translation**, reading time and streaks.
- **Export** to Anki (with example sentences and pictures) or a spreadsheet.
- **Import from [Lute](https://github.com/LuteOrg/lute-v3)**: books, words, pictures and dictionaries.

## Install

Needs macOS 15 or later. Open the `.dmg` and drag Luthier to Applications.

The app isn't notarized by Apple, so the first time macOS refuses to open it. Go to System Settings, Privacy & Security, and choose Open Anyway.

## Build

    Scripts/build.sh      # build/Luthier.app, for this Mac
    Scripts/release.sh    # build/Luthier-<version>.dmg, for Apple silicon and Intel
    Scripts/test.sh

Apple's command line tools are enough; Xcode isn't needed. `LUTE_DB`, `EPUB` and `LANGS` can point `test.sh` to real files for more checks.

- `Sources/LuthierCore`: library, words, languages, import, dictionaries. No interface code, so an iPad app can share it.
- `Sources/Luthier`: the interface, in SwiftUI. The page itself (`PageCanvas.swift`) uses AppKit and still needs a UIKit version.
- `Scripts/dictionary.py`: makes `Resources/dictionary.db` from ECDICT.

## Your data

Everything is in `~/Library/Application Support/Luthier/library.db`, with a copy for each of the last five days it was used. There is no account and nothing is collected.

Looking something up online sends that word to the service whose tab is open: Wiktionary, Youdao, Bing Images (Openverse if Bing gives nothing) or a website you added. Youdao also receives sentences you translate with it; otherwise macOS translates them on the Mac. Bing Images and Youdao have no official interface for this, so they may stop working.

## Credits

- [ECDICT](https://github.com/skywind3000/ECDICT) (MIT) is the built-in dictionary. See `Resources/Notices.txt`.
- [Wiktionary](https://en.wiktionary.org) entries are under CC BY-SA.
- [Lute](https://github.com/LuteOrg/lute-v3) gave the way of learning by reading and many ideas. Luthier shares no code with it.
- *Alice's Adventures in Wonderland*, the sample book, is in the public domain.
