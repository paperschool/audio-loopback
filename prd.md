# LoopbackMic — Product Requirements & Design Document

A native macOS utility that turns the audio output of individual apps into a
selectable microphone, and monitors/routes MIDI — a single composite tool for
the common "read audio, listen to MIDI" plumbing needed by adjacent creative
software.

---

## 1. Vision

Build one lightweight, low-latency macOS app that consolidates the recurring
audio/MIDI utility functions a creator needs:

- **Audio:** capture the sound coming out of specific applications, mix them
  with per-source gain, and expose the result as a normal microphone that any
  app (Zoom, Discord, OBS, a DAW) can select.
- **MIDI:** see every MIDI device on the system, watch its live message stream,
  filter it, and route it onward — including through app-owned virtual ports.

The app is structured as a **tabbed shell** so additional "common function"
tabs (OSC, audio analysis, etc.) can be added later without disturbing existing
features.

---

## 2. Goals & Non-Goals

### Goals
- macOS only, Apple Silicon, **low latency**, lightweight (nothing heavy on the
  realtime path).
- Per-application audio capture exposed as **one** virtual microphone with an
  in-app source picker/mixer.
- Live, glanceable feedback (per-source spectrum "is it firing", master meter,
  MIDI throughput).
- MIDI monitoring **and** routing, plus app-owned virtual MIDI endpoints.
- Personal-use tool: fast to build/iterate, self-signed, manual install OK.

### Non-Goals (v1)
- No separate virtual mic *per* source (single mixed device by design — avoids
  writing a custom Core Audio driver).
- No custom kernel/HAL audio driver (we lean on BlackHole for the loopback pipe).
- No notarized/shareable distribution (ad-hoc signing, single machine).
- No MIDI 2.0 / UMP-native features beyond MIDI 1.0 message handling.

---

## 3. Features

### 3.1 Audio tab — "Loopback Mic"

| Feature | Description |
|---|---|
| **Per-app capture** | Core Audio **process taps** (`AudioHardwareCreateProcessTap`, macOS 14.4+) grab a chosen app's output directly — no manual device rerouting. |
| **Source picker (left)** | Scrollable list of running audio processes. Each has a **flashing dot** when it's actively producing audio, **dim** when stale. Click to add as a source. Auto-refreshes ~2s. |
| **Per-source controls (rows)** | Toggle on/off, editable name, gain, and a live equalizer — full-width rows. |
| **Gain** | Piecewise slider: lower half 0–100% (fine trim), upper half 100–800% (aggressive). **Magnet snap** detents at 50/100/200/500/600/700/800% with tick marks. Unity at center. |
| **Equalizer** | 8-band FFT spectrum per source (vDSP), green→red, showing that a source is "firing". |
| **Mixing → virtual mic** | Enabled sources are gain-applied, mixed, and written into BlackHole; other apps select the virtual mic to hear the mix. |
| **Renameable device** | The virtual mic name is editable in the header and applied live to the Core Audio device; persists across launches. |
| **Master meter** | Peak level of the final mix in the header. |
| **Prettified names** | Nameless helper processes get a readable label from the bundle id (`com.google.chrome.helper` → "Google Chrome Helper"). |

### 3.2 MIDI tab — Monitor + Route + Virtual Port

| Feature | Description |
|---|---|
| **Device list (left)** | Every MIDI source (hardware, IAC buses, other apps' virtual sources) plus our own virtual destination, each with an online/offline dot. |
| **Metadata (middle)** | Name, manufacturer, model, driver, unique ID, online status, virtual/hardware. |
| **Options (middle)** | **Route-to** destination dropdown; **message-type** filter (Notes/CC/Program/Pitch·Touch/Clock·RT/SysEx); **channel** 1–16 grid (All/None); **Pause** + **Clear log**. |
| **Throughput table (right)** | Live message log: Time, Type, Channel, Detail (note names, CC #), Data1/Data2. Filtered by the type/channel toggles; freezes when paused. |
| **Routing** | Forwards filtered messages from a source to any destination in real time. |
| **Virtual endpoints** | `LoopbackMic MIDI Out` (a source other apps read — a route target) and `LoopbackMic MIDI In` (a destination other apps send to — monitorable). The MIDI analog of the virtual mic. |

### 3.3 Shell
- Custom **full-width tab bar** with left-aligned tabs (Audio / MIDI), fixed height, accent-highlighted active tab.
- App icon: microphone with an equalizer-bar grille on a dark squircle.

---

## 4. Engineering Approach

### 4.1 Guiding principles
- **Never block the audio/MIDI realtime threads.** All heavy/UI work happens off
  the callback; realtime threads only touch lock-free/short-critical-section state.
- **Snapshot to the UI.** Meters, spectra, and MIDI logs are computed on the
  realtime thread and published to SwiftUI via timers at ~10–30 fps.
- **Raw Core Audio/MIDI, minimal abstraction.** Direct IOProcs and ring buffers
  for the lowest latency; no AVAudioEngine graph overhead on the hot path.
- **Independent engines behind a shared shell.** `LoopbackEngine` and
  `MidiEngine` share nothing, making the tabbed composite easy to grow.

### 4.2 Audio pipeline
```
                per source
  app audio ──► process tap ──► private aggregate device ──► capture IOProc
                                                                │
                                            ┌───────────────────┤
                                            ▼                   ▼
                                   RingBuffer (SPSC)     MeterProcessor (RMS + 8-band vDSP FFT)
                                            │                   │
                                            ▼                   ▼ (snapshot)
  output IOProc ◄── mix (gain + resample) ◄─┘              SwiftUI meters/EQ
       │
       ▼
  BlackHole (output)  ──loops──►  BlackHole (input)  ══►  "Loopback Mic" aggregate  ══►  other apps
```
- **Capture:** one process tap per source, each wrapped in a *private* aggregate
  device with an IOProc that writes interleaved stereo into a ring buffer and
  runs the meter/FFT. Metering is pre-gain (shows the source firing).
- **Mix/Output:** a single HAL output IOProc on BlackHole pulls each source's
  ring, applies gain, sums, clamps, and writes the mix. Master peak is captured
  here. BlackHole's internal loopback carries the mix to its input.
- **Virtual mic:** a public **aggregate device** wraps BlackHole and is given a
  friendly, renameable name (BlackHole's own name isn't client-settable; an
  aggregate we own is). Its input mirrors BlackHole's, so consumers pick the
  nicely-named device.
- **Latency/perf:** small buffers; `os_unfair_lock` around tiny memcpy critical
  sections; per-source linear resample only when sample rates differ (BlackHole
  is forced to 48 kHz to match taps for the clean 1:1 path).

### 4.3 MIDI pipeline
```
  all sources ──► input port (UMP, MIDI 1.0) ──► MidiReceiver.handle(refCon → runtime)
  virtual dest ──► receive block ───────────────►        │ parse UMP words
                                                          ├─► append to per-source ring (unless paused)
                                                          └─► if routed & passes filter → forward
                                                                   ├─ MIDISendEventList → destination
                                                                   └─ MIDIReceivedEventList → our virtual source
  UI timer (10 fps) ──► snapshot selected source's ring ──► filter ──► SwiftUI Table
```
- `MidiReceiver` runs on CoreMIDI threads with **no actor isolation**; it only
  touches thread-safe state (endpoint refs + the per-source runtime), never
  `@MainActor` data. Source identity is passed via the connection `refCon`.
- Config (route target, type/channel masks, paused) lives on the runtime,
  written from the UI thread and read on the MIDI thread (scalar reads).

### 4.4 Threading & concurrency
- Engines are `@MainActor ObservableObject`s.
- Realtime → UI handoff uses lock-guarded snapshots + `Timer` pumps.
- Background enumeration (Core Audio process list) runs in a detached task; icons
  are cached and results only re-published when the list actually changes (kills
  UI lag spikes).

---

## 5. Tech Stack

| Layer | Choice |
|---|---|
| Language / UI | Swift 5.10, SwiftUI (+ AppKit interop for icons/`NSImage`) |
| Audio | Core Audio (HAL, **process taps**, aggregate devices), AudioToolbox |
| DSP | Accelerate / **vDSP** (FFT, RMS) |
| Permissions | AVFoundation (`AVCaptureDevice` audio authorization) |
| MIDI | CoreMIDI (UMP API, MIDI 1.0 protocol; virtual endpoints) |
| Loopback pipe | **BlackHole 2ch** (open-source MIT virtual audio driver) |
| Project gen | **XcodeGen** (`project.yml`); `objectVersion` patched 77→60 for Xcode 15.4 |
| Signing | Ad-hoc (`-`), hardened runtime, `audio-input` entitlement |
| Target | macOS 14.4+ (Sonoma), Apple Silicon (arm64) |
| Tooling | `generate.sh` (project), `build.sh` (release → /Applications), `tools/makeicon.swift` (icon renderer) |

---

## 6. Key Design Decisions & Tradeoffs

1. **One mic + source picker (not one mic per source).** Avoids dynamic
   multi-device driver work; a single aggregate + in-app mixer covers the use case.
2. **Depend on BlackHole instead of writing a HAL driver.** BlackHole is the
   kernel-side loopback pipe; the app owns all intelligence. Writing an
   `AudioServerPlugIn` would mean `/Library` installs, signing, and `coreaudiod`
   restarts per change — not worth it for personal use.
3. **Aggregate-device wrapper for a custom name.** BlackHole's device name isn't
   client-settable; an aggregate we own is, so "Loopback Mic" is achievable and
   renameable without touching the audio path.
4. **Permission is required for capture.** Process taps run but return **silence**
   until the app holds audio-input (microphone) permission — so the app requests
   it explicitly at startup.
5. **Sample-rate handling.** BlackHole is forced to 48 kHz to match taps
   (clean 1:1); a block-independent linear resampler covers mismatches with minor
   boundary artifacts.
6. **CoreMIDI UMP API over legacy `MIDIPacketList`.** Simpler word-based parsing
   and forwarding for both receive and send.

---

## 7. Build & Run

```bash
# one-time deps
brew install xcodegen
brew install blackhole-2ch          # kernel-side loopback (needs admin)

# generate + build + install to /Applications, refresh icon cache
./build.sh                          # or: ./build.sh .   (into project folder)
open /Applications/LoopbackMic.app
```
- First launch prompts for **microphone permission** (needed for capture).
- In a consuming app, select the virtual mic (default **"Loopback Mic"**).
- `./generate.sh` regenerates the Xcode project (patches `objectVersion`).

---

## 8. Known Limitations

- **Ad-hoc signing resets mic permission on every rebuild** (TCC keys on the code
  signature). A stable self-signed identity would fix persistence; deferred.
- **First-run settle:** a freshly created virtual device can take a few seconds
  to appear to consumers; reselecting the device forces a re-scan.
- **Resampler** is block-independent — tiny boundary glitches for non-48 kHz
  sources.
- **Gain** capped at 800%; output is hard-clamped.
- MIDI handles MIDI 1.0 messages; SysEx is logged as a category, not decoded.

---

## 9. Future Ideas

- Stable self-signed identity so permission survives rebuilds.
- Helper→parent relabeling (map "Chrome Helper" to its parent app + icon).
- MIDI: message-rate stats, note-activity/piano visualizer, SysEx decoding.
- Additional tabs (OSC monitor, audio analysis/scope) — the shell already
  supports it.
- Optional per-source mute-when-tapped, solo, and output device selection.
- Notarized, shareable build with an installer.

---

## 10. Project Structure

```
LoopbackMic/
  App.swift                 App entry; hosts both engines + RootView
  Engine/
    CoreAudioUtils.swift    Property-getter helpers over AudioObjectGetPropertyData
    RingBuffer.swift        SPSC interleaved-float ring (capture → output)
    Metering.swift          RMS + 8-band vDSP FFT, snapshot to UI
    AudioProcessList.swift  Enumerate audio processes; prettify names
    CaptureUnit.swift       Per-source tap → aggregate → capture IOProc
    OutputUnit.swift        Mixer + HAL output IOProc → BlackHole
    VirtualMic.swift        "Loopback Mic" aggregate wrapper (create/rename/persist)
    LoopbackEngine.swift    Orchestrator (sources, meters, permission, mic name)
  Midi/
    MidiModels.swift        Message/endpoint models; thread-safe source runtime
    MidiEngine.swift        CoreMIDI client/ports, virtual endpoints, receive/route
  Views/
    RootView.swift          Full-width tab bar + content switch
    ContentView.swift       Audio tab (header, source picker, rows)
    SourcePickerPanel.swift Left "Add Source" list with live/stale dots
    SourceRow.swift         Toggle / name / snap-gain / EQ / remove
    EqualizerView.swift     8-bar spectrum
    LiveDot.swift           Flashing (live) / dim (stale) indicator
    MidiView.swift          MIDI tab (list / metadata+options / throughput table)
  Assets.xcassets/          App icon
project.yml                 XcodeGen spec
generate.sh                 Regenerate project (+ objectVersion patch)
build.sh                    Release build → install to /Applications
tools/makeicon.swift        Programmatic app-icon renderer
```
