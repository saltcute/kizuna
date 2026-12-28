import Darwin
import Foundation
import KizunaCore

let usage = """
    Try Kizuna's protocols without a phone or a receiving app.

      kizuna-sim send [--yaw 30] [--pitch 12] [--vts-port 21412] [--vmc host:port] [--calibrate] [--seconds n]
          Act as the app, with a made-up face in front of a phone that stands off to one side.

      kizuna-sim receive [--phone ip] [--vts-port 21412] [--vmc-port 39539] [--seconds n]
          Act as the PC: ask the phone for the VTube Studio stream (with --phone), listen for VMC,
          and print what arrives once a second.
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
var options: [String: String] = [:]
var index = 1
while index < arguments.count {
    let name = arguments[index]
    guard name.hasPrefix("--") else { fail("Unexpected “\(name)”.\n\n\(usage)") }
    if name == "--calibrate" {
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
    settings.calibration.startDelay = 1
    let engine = TrackingEngine(settings: settings)
    await engine.start()
    await engine.startSyntheticFace(SyntheticFace(phone: Euler(yaw: number("--yaw", 30), pitch: number("--pitch", 12))))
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

default:
    fail(usage)
}
