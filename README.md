# MW75 Bench (Neurofeedback)

A Flutter desktop app for testing whether wearable, non-invasive EEG can drive
reliable neurofeedback, including in audiology research (tinnitus, hearing
loss, misophonia, hyperacusis). It currently supports the Neurable MW75 Neuro
headphones and provides:

- headset connection, start/stop streaming and signal quality
- live EEG plot, filters and spectrum
- focus feedback (neurofeedback) with calibration
- auditory oddball and eyes-closed alpha test runs, with sound-level calibration
- Lab Streaming Layer (LSL) outlets for EEG, focus and oddball markers

## Features by platform

What works on each computer, and the version each feature came in. Windows
support starts with 1.3.0, which is not released yet: its column is what the
`windows-support` branch and the open pull requests do, as tested on the lab
Windows laptop. Update this table with every change, and give every release a
version number (see `CHANGELOG.md`).

Status: **Yes** works and was tested on that computer · **Built, not tested**
the code is there but has not been checked on hardware · **No** not available ·
**Hidden** in the code but not shown in the app.

| Feature | Since | macOS | Windows |
| --- | --- | --- | --- |
| Connect to the MW75 and stream raw EEG (12 channels) | 1.0.0 | Yes (Bluetooth, IOBluetooth) | Yes (Bluetooth RFCOMM, from 1.3.0) |
| Electrode contact per channel (signal quality) | 1.0.0 | Yes | Yes |
| Live EEG plot, filters, band power and spectrum | 1.0.0 | Yes | Yes |
| LSL outlet for the EEG ("MW75 Neuro Neurable Stream"), for LabRecorder | 1.0.0 | Yes | Yes |
| Saved runs with raw EEG (`eeg.csv`) and results (`run.json`) in Documents/MW75 Tests | 1.0.0 | Yes | Yes |
| Auditory oddball (P300) test | 1.0.0 | Yes | Built, not tested (WASAPI tone player, branch `feature/windows-oddball-tones`); blocked with a message until then |
| LSL oddball markers ("MW75 Oddball Markers") | 1.0.0 | Yes | Built, not tested (comes with the tone player) |
| Eyes-closed alpha test with spoken cues | 1.0.0 | Yes | Yes (cues from 1.3.0) |
| Your focus: calibration and feedback (flame or rocket) | 1.1.0 | Yes | Yes |
| LSL focus outlet ("MW75 Focus") | 1.1.0 | Yes | Yes |
| Hideable side panel | 1.1.0 | Yes | Yes |
| Sound level calibration for the oddball tones | 1.2.0 | Yes | Built, not tested (comes with the tone player) |
| Oddball settings (rare share, tone length, ISI) and trials-used table | 1.2.0 | Yes | Yes (the settings; the test itself waits on the tone player) |
| Participant ID saved with every run | 1.3.0 | Yes | Yes |
| Full-screen participant screens, with an Exit full screen button | 1.3.0 | Yes | Yes |
| Spoken cues in a female US English voice | 1.3.0 | Yes | Yes |
| Quick check (about a minute) for the alpha test and focus calibration | 1.3.0 | Yes | Yes |
| Neurable Focus (the headset's own focus score, over Bluetooth LE) | 1.0.0 | Hidden (does not work with our current device) | No |

## Layout

| Path | What it is |
| --- | --- |
| `lib/main.dart` | App entry point and window layout |
| `lib/mw75_neuro.dart`, `lib/src/` | Headset driver and shared logic: transport/protocol, signal processing, test runs, LSL outlets, UI panels |
| `macos/` | macOS runner. The native Swift code for Bluetooth and tone playback is in `macos/Runner/` (`Mw75NeuroPlugin`, `BleLink`, `ToneStimulator`) and is registered in `MainFlutterWindow.swift` |
| `test/` | Unit and widget tests |
| `scripts/package_macos.sh` | Builds and packages a macOS DMG into `dist/` |
| `docs/` | Protocol notes (`neurable-mw75-protocol.md`) |
| `tools/` | Python/Swift helpers for probing the headset and reading LSL streams |

The previous "EEG Viewer LSL" app is no longer in this tree; it remains on the
`main` branch history from before this restructure.

## Run

```sh
flutter pub get
flutter run -d macos
```

Requires a Flutter beta that satisfies the SDK constraint in `pubspec.yaml`,
and macOS 14+ or Windows 10/11. See the table above for what works on Windows.

## Test

```sh
flutter test
```

See `CHANGELOG.md` for version history.
