// What `telenow.dart` asks of an iPhone: its microphone and its loudspeaker (`Sound.swift`).
import Flutter
import UIKit

public class TelenowPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
    private let sound = Sound()
    private var heard: FlutterEventSink?
    private var playRate = 24_000.0

    public static func register(with registrar: FlutterPluginRegistrar) {
        let plugin = TelenowPlugin()
        registrar.addMethodCallDelegate(plugin, channel: FlutterMethodChannel(name: "ai.telenow.sdk/audio", binaryMessenger: registrar.messenger()))
        FlutterEventChannel(name: "ai.telenow.sdk/mic", binaryMessenger: registrar.messenger()).setStreamHandler(plugin)
    }

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        heard = events
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        heard = nil
        return nil
    }

    public func detachFromEngine(for registrar: FlutterPluginRegistrar) { sound.stop() }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let given = call.arguments as? [String: Any]
        switch call.method {
        case "startPlayback":
            // The engine of an iPhone does both at once: it starts with the microphone.
            playRate = given?["rate"] as? Double ?? 24_000
        case "startCapture":
            return start(rate: given?["rate"] as? Int ?? 8_000, result)
        case "playPcm":
            if let data = (given?["data"] as? FlutterStandardTypedData)?.data { sound.say(TelenowPlugin.samples(data)) }
        case "clearPlayback":
            sound.hush()
        case "setMuted":
            sound.muted = call.arguments as? Bool ?? false
        case "stop":
            sound.stop()
        case "thisApp":
            return result(thisApp)
        default:
            return result(FlutterMethodNotImplemented)
        }
        result(nil)
    }

    private func start(rate: Int, _ result: @escaping FlutterResult) {
        Sound.mayListen { [weak self] may in
            guard let self else { return result(nil) }
            guard may else {
                return result(FlutterError(code: "microphone", message: "The app may not use the microphone. The user can allow it in the settings of the phone.", details: nil))
            }
            do {
                self.sound.muted = false
                try self.sound.start(playRate: self.playRate, listenRate: rate) { [weak self] samples in
                    let bytes = samples.withUnsafeBufferPointer { Data(buffer: $0) }
                    // Flutter is spoken to from here only.
                    DispatchQueue.main.async { self?.heard?(FlutterStandardTypedData(bytes: bytes)) }
                }
                result(nil)
            } catch {
                self.sound.stop()
                result(FlutterError(code: "sound", message: error.localizedDescription, details: nil))
            }
        }
    }

    /// iPhones, like the wire, have the low byte first.
    private static func samples(_ data: Data) -> [Int16] {
        var samples = [Int16](repeating: 0, count: data.count / 2)
        _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return samples
    }
}
