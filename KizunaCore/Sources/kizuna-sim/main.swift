import Darwin
import Foundation
import ImageIO
import KizunaCore
import simd

let usage = """
    Try Kizuna's protocols without a phone or a receiving app.

      kizuna-sim send [--yaw 30] [--pitch 12] [--vts-port 21412] [--vmc host:port] [--landscape] [--upper-body] [--calibrate] [--seconds n]
          Act as the app, with a made-up face in front of a phone that stands off to one side.
          --landscape turns that phone on its side.
          --upper-body also sends made-up arms over VMC.

      kizuna-sim receive [--phone ip] [--vts-port 21412] [--vmc-port 39539] [--seconds n]
          Act as the PC: ask the phone for the VTube Studio stream (with --phone), listen for VMC,
          and print what arrives once a second.

      kizuna-sim pose [--flat] photo.jpg …
          Show what the body detector sees in upright photos, e.g. taken from where the phone will stand.
          --flat works without Vision's 3D request, like an iPhone XR.
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
var options: [String: String] = [:]
var index = 1
while arguments.first != "pose" && index < arguments.count {
    let name = arguments[index]
    guard name.hasPrefix("--") else { fail("Unexpected “\(name)”.\n\n\(usage)") }
    if ["--calibrate", "--upper-body", "--landscape"].contains(name) {
        options[name] = ""
        index += 1
    } else {
        guard index + 1 < arguments.count else { fail("\(name) needs a value.") }
        options[name] = arguments[index + 1]
        index += 2
    }
}

@MainActor func number<T: LosslessStringConvertible>(_ name: String, _ fallback: T) -> T {
    guard let text = options[name] else { return fallback }
    guard let value = T(text) else { fail("\(name) can't be “\(text)”.") }
    return value
}

/// Fixed width, so the columns line up.
func f(_ v: Double, _ digits: Int = 1) -> String { String(format: "%7.\(digits)f", v) }

let seconds = number("--seconds", Double.infinity)
if seconds.isFinite {
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { exit(0) }
}
setlinebuf(stdout)

switch arguments.first {
case "send":
    var settings = Settings()
    settings.vts.port = number("--vts-port", VTS.defaultPort)
    if let vmc = options["--vmc"] {
        let parts = vmc.split(separator: ":")
        guard parts.count == 2, let port = UInt16(parts[1]) else { fail("--vmc needs host:port.") }
        settings.vmc.enabled = true
        settings.vmc.host = String(parts[0])
        settings.vmc.port = port
    }
    settings.vmc.upperBody = options["--upper-body"] != nil
    settings.calibration.startDelay = 3
    let engine = TrackingEngine(settings: settings)
    await engine.start()
    await engine.startSyntheticFace(SyntheticFace(phone: Euler(yaw: number("--yaw", 30), pitch: number("--pitch", 12), roll: options["--landscape"] == nil ? 0 : 90)))
    print("Answering VTube Studio requests on UDP \(settings.vts.port).")

    Task {
        for await event in engine.events {
            switch event {
            case .headStep(let step): print("→ \(step.prompt)")
            case .faceStep(let step): print("→ \(step.prompt)")
            case .captured: print("  captured")
            case .headFinished(.success(let c)):
                print("Head calibrated: phone at yaw \(f(c.phoneOffset.yaw))°, pitch \(f(c.phoneOffset.pitch))°")
                await engine.startFaceCalibration()
            case .faceFinished(.success(let p)): print("Face calibrated: \(p.ranges.count) shapes")
            case .headFinished(.failure(let e)), .faceFinished(.failure(let e)): print("Failed: \(e.reason)")
            case .cancelled: break
            }
        }
    }
    var isFirst = true
    var lastPrint = 0.0
    for await s in engine.snapshots {
        if isFirst && options["--calibrate"] != nil { await engine.startHeadCalibration() }
        isFirst = false
        guard s.time - lastPrint >= 1 else { continue }
        lastPrint = s.time
        let to = (s.vts?.destinations ?? []) + (s.vmc?.destinations ?? [])
        let errors = [s.vts?.error, s.vmc?.error].compactMap { $0 }
        print("yaw\(f(s.rotation.yaw)) pitch\(f(s.rotation.pitch)) roll\(f(s.rotation.roll))"
            + "  \(Int(s.framesPerSecond)) fps → \(to.isEmpty ? "nobody" : to.joined(separator: ", "))"
            + errors.map { "  ! \($0)" }.joined())
    }

case "receive":
    let receiver = PCReceiver()
    do {
        try await receiver.start(
            phone: options["--phone"], phonePort: number("--vts-port", VTS.defaultPort),
            vmcPort: number("--vmc-port", 39539))
    } catch {
        fail("Can't open the port: \(error)")
    }
    while true {
        try await Task.sleep(for: .seconds(1))
        print(await receiver.report())
    }

case "pose":
    let detector = BodyDetector(uses3D: !arguments.contains("--flat"))
    for path in arguments.dropFirst() where path != "--flat" {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
            let photo = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { fail("Can't read \(path).") }
        let start = ContinuousClock.now
        let joints = try detector.joints(in: photo, hands: true)
        let took = ContinuousClock.now - start
        print("\(path)  \(took.formatted(.units(allowed: [.milliseconds])))")
        // As the user would say it: left, up, toward the camera, from each shoulder.
        for (name, shoulder, elbow, wrist) in [
            ("left ", joints.leftShoulder, joints.leftElbow, joints.leftWrist),
            ("right", joints.rightShoulder, joints.rightElbow, joints.rightWrist),
        ] {
            func from(_ joint: Vec3?) -> String {
                guard let joint, let shoulder else { return "not seen" }
                let d = HeadFrame.straightOn * (joint - shoulder)
                return "\(f(d.x, 2))\(f(d.y, 2))\(f(d.z, 2))"
            }
            print("  \(name) elbow \(from(elbow))  wrist \(from(wrist))")
            if let hand = name == "right" ? joints.rightHand : joints.leftHand {
                // T-pose axes: x = along the arm (the right one points along −x), −y = the palm.
                let m = HeadFrame.straightOn * hand.rotation, along = m.columns.0 * (name == "right" ? -1 : 1), palm = -m.columns.1
                print("        hand points\(f(along.x, 2))\(f(along.y, 2))\(f(along.z, 2))  palm faces\(f(palm.x, 2))\(f(palm.y, 2))\(f(palm.z, 2))")
                let bends = (0..<5).map { d in (0..<3).reduce(0.0) { $0 + hand.fingers[d * 3 + $1].angle(to: Quat(ix: 0, iy: 0, iz: 0, r: 1)) * 180 / .pi } }
                print("        bend, thumb to little finger:" + bends.map { " \(Int($0))°" }.joined())
            } else {
                print("        hand not seen")
            }
        }
        var solver = UpperBodySolver()
        solver.push(joints, r: HeadFrame.straightOn, at: 0)
        for i in 0...60 { _ = solver.pose(at: Double(i) / 120) }
        print("  torso turned \(f(solver.pose(at: 0.5).torsoTurn))° to the left")
    }

default:
    fail(usage)
}
