# AGENTS.md

Kizuna is a native iOS app that captures ARKit's 52 Perfect Sync blendshapes and the head pose with
the TrueDepth camera, corrects them with a guided calibration, and streams them to a PC over the
VTube Studio iPhone protocol and the VMC protocol. It ports the calibration of `../VMCAxisCorrection`
(the "reference repo", a TypeScript bridge) into the phone, so no bridge is needed.

Protocol facts and what still needs a live test: [docs/protocols.md](docs/protocols.md).

## Preferences

- **Git:** [Conventional Commits](https://www.conventionalcommits.org) (`feat(core): …`,
  `fix(vmc): …`, `test: …`, `docs: …`, `build: …`, `chore: …`), imperative mood, one commit per
  meaningful step. Each commit builds and passes the tests.
- **Follow the reference repo.** Same frames, signs, thresholds and JSON shapes, so findings carry
  over in both directions. Where Kizuna differs on purpose, it is listed under "Differences".
- **Native only.** Swift, SwiftUI, ARKit, simd, BSD sockets. No third-party dependencies and no
  project generator.
- **Report honestly.** Say what was tested and how. Never call something verified that needs a
  phone or a receiving app until someone has tried it.
- **Keep slow commands short.** Reuse build caches and run independent checks in parallel, but don't
  skip any.
- Comments explain *why*, not what.

## Constraints

- iOS 17+, iPhone with a TrueDepth camera, portrait and landscape. ARKit face tracking does not run in the
  Simulator; there the app uses the synthetic face.
- Swift 6 language mode with complete concurrency checking.
- Everything stays on the LAN. No analytics, no accounts, and no face data written to disk beyond
  the calibration ranges.
- Never edit `../VMCAxisCorrection` from here.
- Never commit signing details (team ID, profiles).
- Xcode 27 is needed for the app. `tools/test.sh` also works with only the Command Line Tools.

## Commands

```sh
tools/test.sh                      # KizunaCore tests; --filter VMC runs a part
xcodebuild build-for-testing -project Kizuna.xcodeproj -scheme Kizuna \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -derivedDataPath build -quiet
xcodebuild test-without-building …  # same arguments: UI tests, about a minute
xcodebuild build -project Kizuna.xcodeproj -scheme Kizuna -destination generic/platform=iOS \
  -derivedDataPath build -quiet CODE_SIGNING_ALLOWED=NO   # compiles for a phone without signing
```

Before committing: the core tests pass, and the app builds without warnings.

## Layout

- `KizunaCore/`: Swift package without UI or ARKit, so all of it is tested on the Mac.
  - `Math/`: pure. `HeadFrame` (frames, calibration, correction), `TurnAxis`, `Euler`, `ARKitPose`.
  - `Face/`: the 52 blendshapes and the face profile.
  - `Body/`: the optional upper body. `BodyDetector` (Vision; joints from a picture),
    `HandFitter` (flat hand points → wrist and finger bends) and `UpperBodySolver` (joints → bone
    rotations, smoothing, resting pose).
  - `Calibration/`: the two guided routines, as value types fed with frames. They have no timers;
    time comes from the frames.
  - `Protocols/`: pure encoders for VTS, VMC and OSC.
  - `Output/`: UDP sockets and the two senders.
  - `Engine/`: `TrackingEngine` ties it together; `SyntheticFace` is the made-up user.
  - `Storage/`: placements and JSON files.
  - `Sources/kizuna-sim`: the command-line sender and receiver.
- `Kizuna/`: the app. `CameraSource` (ARKit), `BodyTracker` (runs the detector beside it), `Cues` (speech and beeps), `AppModel`, `Views/`.
- `KizunaUITests/`: taps through both calibrations in the Simulator.
- `tools/reference-fixtures.mts`: computes the test vectors with the reference repo's code.

The Xcode project uses synchronized folders: new files in `Kizuna/` need no project change.

## Architecture rules

- `TrackingEngine` is an actor on its own `DispatchSerialQueue`. ARKit and the sockets call back on
  that queue, so frames go straight through (`ingest` → `assumeIsolated`). Don't add `await` to the
  frame path.
- The UI only sees `snapshots` (15 Hz, newest only) and `events` (all, in order).
- The body detector takes longer than a frame. It runs on its own queue, one picture at a time, and
  must never hold up the face.
- Senders are confined to the engine. A changed port or host reopens them; everything else applies
  live.
- The identity calibration must stay an exact passthrough (a test checks it).
- Blendshape names are converted only at protocol boundaries. The face profile is the only thing
  that changes values, and never the `eyeLook*` gaze shapes.
- Don't "fix" a sign without a live test. Record the result in `docs/protocols.md`.

## Differences from the reference repo

- **Up comes from gravity**, not from assuming the phone is level. So the optional "lean left" step
  is gone, and a phone standing at an angle needs nothing special.
- **Landscape:** the phone frame stays fixed to the phone. Gravity tells which edge is up
  (`ScreenEdge`), which keeps an uncalibrated head upright and turns a calibration along with the
  phone. The screen's own rotation is not used, since it can be locked.
- **Phone moved:** a lasting change of the gravity direction also raises the warning.
- **Spoken prompts and a get-ready delay:** the user has to lean in to press the button, and then
  looks at the monitor rather than at the phone.
- **VMC moves the root and leans the Spine**, since VMC has no head position.
- **Smoothing:** a One Euro filter steadies the head and the eye rotations (`HeadSmoother`), after the
  correction, so calibration sees raw data. Blendshapes are not smoothed. 0 is an exact passthrough.
- **Mirror tracking** is applied last (`OutputFrame.mirrored`), so calibration and the app's own
  screens keep the real sides.
- **Upper body:** arms, fingers and torso turn over VMC, optional. The reference repo only corrects a head.
- **Body calibration:** the position calibration also measures the shoulders and the lean when they are
  in view (`BodyCalibration`). It is optional in the saved file, so older calibrations still load.
- **Not ported:** two-phone fusion, the web UI, the hotkey and VNyan triggers.
