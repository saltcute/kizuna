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
- **Keep slow commands short.** Reuse build caches and run independent checks in parallel.
- Comments explain *why*, not what.

## Constraints

- iOS 17+, iPhone with a TrueDepth camera, portrait only. ARKit face tracking does not run in the
  Simulator; there the app uses the synthetic face.
- Swift 6 language mode with complete concurrency checking.
- Everything stays on the LAN. No analytics, no accounts, and no face data written to disk beyond
  the calibration ranges.
- Never edit `../VMCAxisCorrection` from here.
- Never commit signing details (team ID, profiles).
