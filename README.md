# Kizuna

ARKit face and body tracking app with VTube Studio Compatible and VMC output. Requires iOS 18 and above.

Body tracking uses a fallback method on iOS 18 that has much worse tracking quality.
Body tracking is also generally less reliable even on iOS 26 and above.

This exists because none of the apps currently on the App Store have a proper calibration steps that account for the phone being off-centred. Kizuna adds a optional clibration step that allows your avatar to move forward correctly even if you phone is at an angle.