# LoopbackMic

A native macOS app that turns the audio output of other apps into a microphone, and monitors and routes MIDI.

- **Audio tab:** pick running apps, set a gain for each, and mix them into one virtual mic that Zoom, Discord, OBS or a DAW can select.
- **MIDI tab:** watch the live message stream from any MIDI source, filter it by type and channel, and route it to any destination.

This is a personal-use tool. It is ad-hoc signed and not notarized, so macOS asks you to approve it the first time.

## How it works

```
app audio -> process tap -> gain + mix -> BlackHole -> "Loopback Mic" -> other apps
```

Core Audio process taps capture each app's output directly. The mix is played into [BlackHole](https://github.com/ExistentialAudio/BlackHole), a virtual audio driver that loops it back as an input. LoopbackMic wraps BlackHole in an aggregate device so the mic can have its own name.

The MIDI side also publishes two virtual ports: `LoopbackMic MIDI Out` (other apps read from it) and `LoopbackMic MIDI In` (other apps send to it).

See [prd.md](prd.md) for the full design and tradeoffs.

## Download

Needs macOS 14.4+ on Apple Silicon.

1. Install BlackHole: `brew install blackhole-2ch`. Restart if it doesn't show up as an audio device.
2. Download `LoopbackMic.zip` from [Releases](https://github.com/paperschool/audio-loopback/releases), unzip it and move the app to Applications.
3. Allow the app to open. It isn't notarized by Apple, so macOS blocks it by default. Only do this if you trust the download. Either run:

   ```bash
   xattr -dr com.apple.quarantine /Applications/LoopbackMic.app
   ```

   or try to open it, then go to System Settings > Privacy & Security and click **Open Anyway**.
4. Open the app and allow microphone access when asked, then follow [Using it](#using-it).

After updating, repeat step 3. You may also need to allow microphone access again.

## Build requirements

| Tool | Notes |
|---|---|
| macOS 14.4+ | Needed for process taps. Developed on Apple Silicon. |
| Xcode | Full Xcode, not just the Command Line Tools. Developed with 15.4. |
| [Homebrew](https://brew.sh) | Installs the two below. |
| XcodeGen | Generates the Xcode project from `project.yml`. |
| BlackHole 2ch | Virtual audio driver. Installing it needs an admin password. |

## Build from source

```bash
brew install xcodegen
brew install blackhole-2ch
```

Restart your Mac if BlackHole doesn't show up as an audio device. Then, from the repo root:

```bash
./build.sh
open /Applications/LoopbackMic.app
```

`build.sh` replaces any existing `/Applications/LoopbackMic.app` and restarts the Dock to refresh the icon. To install somewhere else, pass a folder: `./build.sh ~/Desktop`.

## Using it

1. Allow microphone access when asked. Without it, captured audio is silent.
2. In the Audio tab, click an app under **Add Source**. A flashing dot means it is playing audio.
3. In the other app, choose **Loopback Mic** as the microphone.

To rename the mic, edit **Mic device** in the header and press Enter.

## Troubleshooting

| Problem | Fix |
|---|---|
| "BlackHole not found" | Install BlackHole, then relaunch LoopbackMic. |
| Source added but its equalizer is flat | Check System Settings > Privacy & Security > Microphone. Rebuilding can reset this permission, because the app is ad-hoc signed. |
| Browser is listed but silent | Browsers often play audio from a helper process. Add the entry with the flashing dot, such as "Google Chrome Helper". |
| Mic is quiet or silent in the other app | If the orange warning is showing, click **Set to 100%**. |
| Mic is missing in the other app | Wait a few seconds, then reopen its device list. |

## Development

`LoopbackMic.xcodeproj` is generated and not committed. Change build settings in `project.yml`, not in Xcode, or they will be overwritten.

```bash
./generate.sh                  # create the project; rerun after adding or removing files
open LoopbackMic.xcodeproj     # build and run from Xcode
CONFIG=Debug ./build.sh .      # debug build, installed into the repo folder
```

`generate.sh` also lowers the project format version so Xcode 15.4 can open it.

| Path | Contents |
|---|---|
| `LoopbackMic/Engine/` | Audio capture, mixing, metering, virtual mic |
| `LoopbackMic/Midi/` | MIDI ports, parsing, filtering, routing |
| `LoopbackMic/Views/` | SwiftUI interface |
| `tools/makeicon.swift` | Draws the app icon |
| `project.yml` | XcodeGen project spec |

### Releasing

Every push to `main` is built by GitHub Actions. To publish a release, push a version tag:

```bash
git tag v1.0.0
git push origin v1.0.0
```

The tag sets the app's version number.

## Contributing

Read the commit rules in [CONTRIBUTING.md](CONTRIBUTING.md) and run its setup commands first.

1. Branch from `main` and keep each change focused.
2. Don't block the realtime audio and MIDI callbacks: no allocation, file access or UI work there. Pass data to the UI through snapshots, as the meters do.
3. There are no automated tests. Check that `./build.sh .` succeeds, then try your change with real audio or MIDI.
4. Open a pull request saying what changed and how you tested it.

For bugs, include your macOS version, the app being captured and the app using the mic.

## Author

Created by [paperschool](https://github.com/paperschool). Built with Claude Code.

## License

[MIT](LICENSE)
