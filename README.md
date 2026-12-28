# RhythMuse

Local music player for iOS 16 or later, written in SwiftUI. Its design is based on
[Mochy Music](https://github.com/realidkroo/Mochy-Music). It is not affiliated with that project.

## Features
- Home, search, library, favorites, playlists and history
- Five player styles: Flagship, Classic, Turntable, Poster and Lyrics
- Synchronized lyrics (`.lrc` file, embedded, or downloaded from [LRCLIB](https://lrclib.net))
- Editable queue, crossfade between tracks and timer
- 10-band equalizer, bass, envelope, speed and pitch
- Lock screen controls

## Installation
1. Open the **Actions** tab and go to the latest successful run of **Build IPA**.
2. Under **Artifacts**, download `RhythMuse-ipa` and extract the zip.
3. Install `RhythMuse.ipa` with SideStore.

To update, install over the existing app without deleting it: deleting the app removes the music copied inside.

## Adding music
Use the **+** button in Library, or copy files to Files > On My iPhone > RhythMuse.

Formats: mp3, m4a, aac, flac, wav, aiff and caf. ogg and opus are not supported.

Files are organized in two folders inside the app's folder in the Files app: `Music` (songs) and `Lyrics`. `Lyrics` mirrors the folders of `Music`, so the lyrics of `Music/Rock/song.mp3` are `Lyrics/Rock/song.lrc`. Anything copied outside those folders is moved into place the next time the app is opened.

In song lists, swipe right to play next and swipe left to add or remove a favorite. Long-press a song and choose Select to act on several at once.

## Structure
| Path | Contents |
|---|---|
| `Sources/App.swift`, `Shell.swift` | Startup, navigation and mini player |
| `Sources/Home.swift`, `Browse.swift`, `Collection.swift`, `Settings.swift` | Screens |
| `Sources/NowPlaying.swift` | Player and its styles |
| `Sources/Player.swift` | Audio engine |
| `Sources/Library.swift`, `Models.swift` | Library and data |
| `Sources/Lyrics.swift` | Lyrics |
| `Sources/Components.swift`, `Theme.swift` | Shared visual elements |
| `Resources/` | Icon, fonts and licenses |
| `project.yml` | Project definition ([XcodeGen](https://github.com/yonaskolb/XcodeGen)) |

## Building on a Mac
```sh
brew install xcodegen
xcodegen generate
open RhythMuse.xcodeproj
```

## Contributing
Fork the repo, create a branch and open a pull request. Every change is built automatically.
Do not upload passwords, keys or music.

## License
[GPL-3.0](LICENSE). Inter font under [SIL OFL 1.1](Resources/OFL-Inter.txt).
