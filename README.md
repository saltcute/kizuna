# Kizuna

An iPhone app that captures ARKit's 52 Perfect Sync blendshapes and your head pose, and sends them
to your PC over the VTube Studio iPhone protocol (VNyan and other apps that accept it) or the VMC
protocol.

Tracking apps assume the phone is straight in front of you. When it stands to one side, leaning
toward the monitor makes the avatar lean diagonally. Kizuna measures where the phone is and corrects
for it on the phone itself, with the calibration from the Off-Axis Bridge (`VMCAxisCorrection`) and
no bridge on the PC.

**This is a prototype.** It has been tested with a made-up face and only briefly on a phone. The
[live checklist](docs/protocols.md#live-checklist) lists what to check first.

## Run it

You need Xcode 27 and an iPhone with Face ID on iOS 17 or later. In the Simulator the app runs with a
made-up face.

1. Create `Config/Local.xcconfig` with your team ID and a bundle ID of your own. It is not committed.

   ```
   DEVELOPMENT_TEAM = ABCDE12345
   KIZUNA_BUNDLE_ID = com.yourname.kizuna
   ```

2. Open `Kizuna.xcodeproj`, choose your iPhone and press Run.
3. Allow the camera and the local network when asked.

You can also pick the team in Xcode under Signing & Capabilities, but that writes it into the project
file, so don't commit that change.

## Use it

1. **Connect.**
   - *VNyan and other apps with VTube Studio phone tracking:* choose VTube Studio as the tracker and
     enter the phone's IP, which the Track tab shows. Close VTube Studio on the phone first.
   - *VMC:* turn it on in Settings and enter the PC's address and port.
2. **Calibrate position.** Sit normally, lean straight toward your monitor and hold, then sit back
   and turn your head left and right. The instructions are spoken, so keep looking at the monitor.
3. **Calibrate face** (optional). Relax your face, close your eyes until the beep, then open them
   wide. Your relaxed face then sends 0, and closed eyes send 1.

**Upper body** (optional, experimental, VMC only): turn on "Track upper body" in Settings to send your
arms, the turn of your torso, and your hands and fingers too. The phone has to see your elbows and
hands, so it needs more distance than for the face alone. What it can't see comes to rest. The body
tracking rate (5–60 fps) is an upper limit; the Track tab shows the real one.

**Streaming tab:** an empty black screen for while you stream. Tap it to hide the tab bar too,
and tap again to bring them back. Tracking keeps running.

**Mirror tracking** (Settings): the avatar moves like your reflection, in both protocols.

The phone can stand in portrait or landscape. Turning it after calibrating keeps things roughly right,
but calibrate again for the best result.

If the phone has several spots, save a placement for each. Kizuna warns you when the phone seems to
have moved since it was calibrated.

Kizuna can't feed VTube Studio on the PC, which doesn't accept this protocol.

## Without a phone

```sh
cd KizunaCore
swift run kizuna-sim send --calibrate               # act as the app, with a made-up face
swift run kizuna-sim receive --phone 192.168.1.20   # act as the PC, and print what arrives
swift run kizuna-sim pose photo.jpg                 # what the body detector sees in a photo
```

See [AGENTS.md](AGENTS.md) for the code layout and conventions.
