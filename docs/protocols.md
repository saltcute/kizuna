# Protocols and axis conventions

What is known, where it comes from, and what still needs a phone and a receiving app. Anything
marked **UNVERIFIED** can be corrected in the app under Settings → Fix a reversed direction.

## Frames

As in the reference repo:

- **Canonical phone frame:** x = right as the user sees the screen, y = up the screen, z = out of
  the screen toward the user. Metres.
- **User frame:** x = the user's left, y = up, z = forward, toward the monitor.
- **Euler angles:** H = Ry(yaw)·Rx(pitch)·Rz(roll), degrees. For a head facing the phone, +yaw turns
  toward the user's left, +pitch looks up, +roll tilts the head toward the user's left.

## ARKit (input)

Sources: the headers in the iOS 27.3 SDK (`ARFaceAnchor.h`, `ARCamera.h`).

**First run on a phone** (2026-12-27, iPhone 17, iOS 27.2, held in the hand): about 60 fps over Wi-Fi,
a plausible distance (43 cm), and eyes looking down while the head was tilted up against the phone, as
expected.

- **Face space:** right-handed; x = the face's own left, y = up, z = out of the face.
- **The world is mirrored,** like a selfie. With `ARCamera.viewMatrix(for: .portrait)`, x and y are the
  screen's right and top, but z points into the screen while the user is at −z. Those axes are
  left-handed, so everything ARKit reports is a mirror image: head position, turn and tilt.
  `ARKitPose` undoes it. The matrices themselves are proper rotations, so they don't give it away.
  - Seen 2026-12-27 on an iPhone 17 (iOS 27.2) in landscape: up was (−0.95, −0.02, −0.31) for the
    motion sensor (screen right, top, out) and (−0.95, −0.02, +0.31) for ARKit. Before the fix, a
    calibration put the camera on the left when it stood on the right.
  - The camera pictures are mirrored as well: the face is where ARKit projects it.
- **Left and right in the blendshapes are mirrored too.** On the iPhone 17 a wink with the left eye
  raised ARKit's `eyeBlinkRight` (2026-12-27), although the header says that is the face's right eye.
  `CameraSource` swaps every Left/Right pair and the two eye rotations. Only the wink was tried first; the
  others, such as `jawLeft` and `mouthLeft`, follow from the same mirroring. The user found all sides right afterwards.
- **Names:** ARKit's string constants are `eyeBlink_L`, its property names `eyeBlinkLeft`. Kizuna
  maps the properties one by one.
- **Up:** the world is aligned with gravity, so the view matrix also gives the up direction.
- **Landscape:** the portrait view matrix is used however the phone stands, so the frame is fixed to
  the phone. `ScreenEdge` works out from gravity which edge is up.

- **The head pose is noisy.** iPhone 12 mini (iOS 27.3.1, 2026-12-28), read from the VTube Studio stream
  over USB, user still: about 0.04° and 0.03 cm in depth at 50–65 cm, 0.09–0.14° and 0.3 cm beyond 1 m. The
  near sample was only 3 s and the light wasn't controlled. The synthetic face through the same engine had
  0.001°. `HeadSmoother` steadies it.
- **The 12 mini is noisier than an XR.** Both unsmoothed, user still, beyond 1 m, 20 s each (2026-12-28; the
  same spot and light were asked for, not checked): yaw / pitch 0.067° / 0.085° on the 12 mini (iOS 27.3.1)
  against 0.026° / 0.033° on the XR (iOS 18.7), depth 0.19 cm against 0.045 cm. **Unknown** whether that is this
  one phone, the model or the iOS version.
- **Light matters.** Same 12 mini, unsmoothed, 4 × 10 s per test (2026-12-28): in a dim room (ISO 1600–2000,
  mostly at 1/61 s, 120 cm) yaw / pitch noise was 0.078° / 0.056° and depth 0.24 cm; with a lamp (ISO 500–640,
  115 cm) 0.046° / 0.028° and 0.08 cm. The depth map's own noise was 0.11 cm both times, so the grainy picture
  is the likely link. Heat, the video format and a wobbling phone were ruled out. `LowLightDetector` warns above
  ISO 1000. Its limits come from this one phone, and other phones may need others.

## Upper body (input, optional)

Sources: the Vision headers in the iOS 27.3 SDK, and measurements on four public-domain portraits on a
Mac (`kizuna-sim pose photo.jpg` repeats them).

- **Turning the phone:** the 3D request keeps state and fails for good once the picture's shape
  changes, so `BodyDetector` starts a new one.
- **Two Vision requests:** the 3D one always returns a whole body and makes up the joints it can't
  see, even below the edge of the picture. The 2D one gives those a confidence of 0, so it decides
  which joints count. Hips don't have to be visible.
- **No 3D on an iPhone XR** (iOS 18.7, 2026-12-27): the 3D request returns nobody within about 10 ms and
  without an error, on the Neural Engine (the only processor it offers) and with `usesCPUOnly`, while
  the 2D one sees the person. `FlatArms` then guesses the depth from typical arm lengths, assuming the
  arms are in front of the body. The torso's turn isn't tracked there. `kizuna-sim pose --flat` shows it.
  - **Chip or iOS? Not settled.** Apple's sample page asks for "an A12 chip or later", which the XR has,
    and the API reference names no chip. It also asks for all limbs to be visible, but an iPhone 17
    (iOS 27.2) and the Mac find people cut off at the waist. No report of the same failure was found.
  - **What would settle it:** the photos on the XR (rules out Kizuna's pictures), and an A13 or newer
    phone on iOS 18 (chip against iOS).
  - `Body3DSupport` warns on every A12 iPhone from the start, and on others once 3D keeps finding nobody.
- **Axes:** `cameraOriginMatrix`'s rotation × `position` gives x = right in the picture, y = up,
  z = toward the camera; projecting that reproduces Vision's own picture coordinates with no error.
  `cameraRelativePosition` leaves the rotation out, so it isn't used.
- **Accuracy:** a mirrored photo gave the opposite torso turn within 5–12°. Distance from the camera is
  Vision's estimate; the TrueDepth data isn't used.
- **Speed:** about 70 ms per picture on the Mac. On an iPhone 17 about 17 ms, hands included, and 60
  per second with the face still at 60 (2026-12-27, 25 s, not yet warm). On an iPhone XR 45 ms with the 2D
  fallback. It was hot at the time (thermal state serious), so the body was held to 5 per second, and
  the face came at 30 per second. **Unknown** when cool.
- **Arms from depth:** Vision's 3D shoulders agreed with the depth map on an iPhone 17 (2026-12-27; 11°
  median), but the upper arms were 21–30° off it, with moments of 45°. So the phone's angle was
  applied and the arms themselves were off. `DepthArms` takes elbow and wrist from the depth map, or
  from the bone's length while something is in front of them. Whether the avatar's arms are right now
  **still needs a live test**, as does the correction for hands away from the picture's middle.
- **Shoulders and lean** are measured during the position calibration (`BodyCalibration`): the gap
  between head and chest, how far the chest goes in a lean, and what counts as facing forward. The
  hips are behind the desk, so they aren't measured themselves. First real run, iPhone 12 mini
  (iOS 27.3.1, 2026-12-27): the chest went 0.76 of the head's way, torso offset −0.5°.
- **Face rate when hot:** Kizuna doesn't limit it; ARKit does. On an iPhone XR (iOS 18.7.13, thermal
  state serious, 2026-12-28) every format gave 30 fps, also 720p at 60, and ARKit offers no capture
  device to set for face tracking (`configurableCaptureDeviceForPrimaryCamera` is nil). Exposure was
  1/60 s, so dim light is not the likely reason.
- **Leaning or moving:** `LeanEstimator` compares the head with the chest, whose distance comes from
  the TrueDepth depth map. Measured on an iPhone 17 (2026-12-27): leaning, the chest went 60–67% as far
  as the head; rolling the chair, 94%. The gap between them was steady within 4 mm. The neutral gap is
  learned whenever the head is within 4 cm of the calibrated position.
- **Hands:** Vision only gives 21 flat points per hand. `HandFitter` bends a model hand until it fits
  them, helped by the bends' limits and the forearm's direction. A finger pointing at the camera stays
  hard to read, and hands far from the middle of the picture are seen at an angle that isn't corrected.
- **Mirrored pictures:** see ARKit above. Vision's 3D request fails with every mirrored orientation, so
  it gets the picture upright but mirrored, and the joints are put right afterwards. Left and
  right were confirmed live on an iPhone 17. If the avatar raises the wrong one: Settings → Fix a reversed direction → Swap left
  and right arms.

## VTube Studio iPhone protocol (output)

Source: <https://github.com/DenchiSoft/VTubeStudioBlendshapeUDPReceiverTest>, and the reference
repo's live tests with VNyan.

- The PC sends `{"messageType":"iOSTrackingDataRequest","time":2.5,"sentBy":"App","ports":[11125]}`
  to phone:21412 about once a second. `time` is 0.5–10 s. The phone streams one JSON object per
  frame to the sender's IP, on every listed port.
- **Rotation:** degrees, x = −yaw, y = −pitch, z = roll. x and y were verified live in the reference
  repo. The roll sign is **UNVERIFIED**.
- **Position:** units of about 10 cm, x mirrored. x was verified live; y and z are **UNVERIFIED**.
- **EyeLeft / EyeRight:** the source only says "eye rotation". Kizuna sends degrees, x = down
  positive, y = right positive, z = 0. **UNVERIFIED**.
- **Left and right of the face** are swapped back to ARKit's own, mirrored names: the user's left wink
  is sent as `EyeBlinkRight`, and `EyeLeft` is the user's right eye. With the user's real sides, as VMC
  sends them, the avatar's face was mirrored (seen 2026-12-28), so the receiver seems to swap them
  itself. With the swap the user found it right (2026-12-28, iPhone 12 mini). The direction of the eye
  rotations was not reported on separately.
- **Hotkey:** always −1 (none pressed).
- The protocol is for third-party PC apps. It does not reach VTube Studio on the PC; that would need
  its plugin API.

## VMC protocol (output)

Source: <https://protocol.vmc.info/english>, and its Japanese pages for the packet size.

- OSC over UDP, to port 39539 by default. Bundles are kept within 1400 bytes (the spec asks for
  1500), so one frame is two or more packets, with `/VMC/Ext/Blend/Apply` last.
- `/VMC/Ext/OK` sends loaded = 1, calibration state (3 calibrated, 0 not), mode 0, and whether the
  face is tracked.
- **Coordinates:** the spec doesn't state them. Kizuna uses Unity's left-handed axes.
  **UNVERIFIED** in a receiving app.
- **Bones:** `Head`, plus `Spine` with "Lean the body", plus the eye bones if turned on. Positions
  are 0. The spine's lean is taken back out of the head, so the head keeps its tracked direction.
- **Moving:** `/VMC/Ext/Root/Pos` (name `root`) moves the whole avatar by a share of the head's offset,
  left/right and forward/back; the rest leans the spine. Not the `Hips` bone's position: that includes
  the model's hip height, which Kizuna doesn't know. EVMC4U applies the root by default; VNyan's docs
  don't mention it, but it follows it (tried 2026-12-27).
- **Upper body:** with "Track upper body", also `LeftUpperArm`, `LeftLowerArm`, `RightUpperArm` and
  `RightLowerArm`, and `Spine` turns with the shoulders. Rotations are relative to a T-pose, as in a
  normalized VRM model. With "Track hands and fingers", also `LeftHand`,
  `LeftThumbProximal` … `LeftLittleDistal` and the same for the right: Unity's names. The thumb's rest
  direction differs between models. **UNVERIFIED** in a receiving app. A receiver
  that also applies bone positions would need that turned off, since Kizuna doesn't know the model's.
- **Blendshape names:** the spec calls names case-sensitive and doesn't list ARKit's. PascalCase
  (`EyeBlinkLeft`) is the default, camelCase an option.

## Local network permission

Source: Apple's TN3179. Sending UDP needs permission, receiving unicast doesn't. So a PC's request
always arrives, and the app asks for permission at launch by connecting a socket (best effort, as
Apple puts it). The Simulator doesn't have this permission at all.

## Tested without a phone

- The math matches vectors computed by the reference repo's code (`tools/reference-fixtures.mts`).
- The reference bridge, with its VTS input pointed at `kizuna-sim send`, accepted the stream, and its
  own calibration measured the phone at 30.01° / 12.00° (set to 30° / 12°).
- OSC bytes match the reference repo's encoder.

## Live checklist

Do this once with a phone. Record the results here with the date.

1. **Plot, before calibrating.** Lean left, rise up, lean toward the phone: the orange dot should go
   left, up and toward the monitor. If not, that axis is wrong in `ARKitPose`; flip it under
   "Camera" and note it here.
2. **Calibrate with the phone about 30° to one side.** The result should name the right side and
   roughly the right angle. Leaning straight forward should draw a vertical blue line.
3. **Blendshapes.** Wink your left eye: `eyeBlinkLeft` should rise. Move your jaw left: `jawLeft`.
4. **VNyan, VTube Studio input.** Turn, nod, tilt, lean left, rise and lean forward. Note which
   signs are right, roll and position y/z above all.
5. **A VMC receiver.** The same six movements, with "Lean the body" on.
6. **Local Network.** Is the question shown on first launch? With access denied, does the output row
   say so?
7. **Landscape,** both ways round, without and with a calibration: the avatar stays upright, and
   leaning left still goes left.
8. **Upper body.** Raise your left arm: the Track tab should say it tracks that arm when the right one
   is hidden, and the avatar should raise its left arm. Then reach forward, bend an elbow and turn your
   shoulders. Note the rate on the Track tab, and whether the face stays at 60 fps.
9. **An hour of use,** with and without the upper body. Does the phone get hot, or the frame rate drop?
