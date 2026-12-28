# score-seek

<img src="ScoreSeek/Assets.xcassets/AppIcon.appiconset/icon_128.png" alt="score-seek icon" width="96">

score-seek is a macOS app for following sheet music along with a recording. It links places in a PDF score to moments in a YouTube Music or YouTube recording, so you can click a rehearsal mark and hear the music from there.

## Background

When you study or practice a piece with a recording, finding the same place in both the score and the audio means a lot of scrubbing back and forth. score-seek lets you mark up the score once, then use those marks to navigate:

- **Markers on the score:** draw markers over rehearsal letters, measure numbers or movement starts while you listen. Each one remembers the current playback time.
- **Jump to any marker:** click a marker to move playback there, or pick one from the sidebar to move both the score and the playback.
- **Auto-follow:** the score scrolls to keep up with the music.
- **Compare recordings:** attach several recordings to one score. Markers belong to the score, and each recording has its own timestamps for them.
- **Multi-track recordings:** albums and playlists with a track per movement play through in order.
- **Rehearsal markers:** mark the passages you want to practice, separately from the markers linked to the recording. They only appear while the sidebar's Rehearsal tab is selected.
- **Practice controls:** change playback speed, skip in small steps, or jump between markers from the keyboard.

Audio plays through YouTube's own web player, embedded in the app. score-seek doesn't download recordings, and it needs an internet connection to play them. It is not affiliated with YouTube or Google, and changes to their sites may break it.

## Installation

There are no prebuilt downloads yet, so you need to build the app yourself.

### Requirements

- macOS 14 or later
- [Xcode](https://developer.apple.com/xcode/) (the full app, not just the command line tools)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), which you can install with [Homebrew](https://brew.sh): `brew install xcodegen`

### Build and install

```sh
git clone https://github.com/sburnett/score-seek.git
cd score-seek
scripts/build.sh --install
```

This builds the app and copies it to `/Applications/ScoreSeek.app`, replacing any existing copy. To update later, quit the app, run `git pull`, then run the script again.

## Getting started

1. Press `⌘O` to import a PDF score. The PDF stays where it is on disk.
2. Add a recording. Either press `⌘U` and paste a YouTube Music or YouTube link, or press `W` to open the web player and add what you find there. You can sign in to YouTube Music in the web player.
3. Start playback. When the music reaches a place you want to mark, hold `Option` and drag a rectangle over it on the score, then type a name and press `Return`.
4. Click a marker to jump to that point in the recording.

Orange markers have no timestamp in the current recording. `Option`-click one to set it to the current playback time.

### Keyboard shortcuts

| Shortcut | Action |
| :--- | :--- |
| `Space` | Play / pause |
| `←` / `→` | Skip back / forward 5 seconds |
| `⇧←` / `⇧→` | Skip back / forward 1 second |
| `[` / `]` | Previous / next marker with a timestamp |
| `A` | Toggle Add / Sync Marker mode |
| `F` | Toggle auto-follow |
| `W` | Toggle the web player |
| `⌘F` | Search markers |
| `⌘O` | Import a PDF score |
| `⌘U` | Add a recording or track from a URL |
| `⌘+` / `⌘-` / `⌘0` | Zoom in / zoom out / fit width |
| `⌥⌘S` | Toggle the sidebar |
| `⌘Z` / `⇧⌘Z` | Undo / redo marker edits |

### Your data

Your library is stored as readable JSON files in `~/Library/Application Support/score-seek/`. You can choose another folder in Settings, such as one in iCloud Drive. The library refers to your PDFs but doesn't contain them, so back those up separately.

## Development

`scripts/build.sh` generates the Xcode project from `project.yml` and builds a Release app at `build/Build/Products/Release/ScoreSeek.app`.

| Option | Effect |
| :--- | :--- |
| `--debug` | Build the Debug configuration instead |
| `--test` | Run the unit tests before building |
| `--install` | Copy the built app to `/Applications` |
| `--clean` | Delete the `build` directory first |

To work in Xcode, generate the project and open it:

```sh
xcodegen generate
open ScoreSeek.xcodeproj
```

`ScoreSeek.xcodeproj` is not checked in. Make project changes in `project.yml`, and run `xcodegen generate` again after changing it or adding, moving or removing files.

See [docs/DESIGN.md](docs/DESIGN.md) for the app's behavior and architecture.

## License

[MIT](LICENSE)
