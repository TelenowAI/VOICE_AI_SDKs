// The microphone and the loudspeaker of one call. It moves samples (16 bit, one channel) and knows neither the server nor
// who made it. The same file is in the packages for Swift, Flutter and React Native. It may be called from any thread.
#if os(iOS)
import AVFoundation
import Foundation

final class Sound {
    enum Failure: Error { case noMicrophone }

    /// The user is not heard for now.
    var muted = false
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var spoken: AVAudioFormat?
    private var hears: (([Int16]) -> Void)?
    private var rate = 8000
    private var watched: [NSObjectProtocol] = []
    /// One at a time: the voice comes from the line, a stop from the user, a change from the phone.
    private let one = NSRecursiveLock()

    /// Asks the user, once for ever. Without a yes the system gives silence, and the call would seem to work.
    static func mayListen(_ then: @escaping (Bool) -> Void) {
        AVAudioSession.sharedInstance().requestRecordPermission { may in DispatchQueue.main.async { then(may) } }
    }

    /// From now on the agent can be heard, and the user is, on a thread of its own. `playRate`: of all that `say` gets.
    /// `cleans`: the phone takes the agent's own voice out of what the microphone hears.
    func start(playRate: Double, listenRate: Int, cleans: Bool = true, hears: @escaping ([Int16]) -> Void) throws {
        one.lock()
        defer { one.unlock() }
        stop()
        self.hears = hears
        rate = listenRate
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: cleans ? .voiceChat : .default, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)

        // The engine takes for granted that what it is given has the format of this connection. Without one it would play a
        // voice at double speed, or stop the app over one channel in place of two.
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: playRate, channels: 1, interleaved: false)
        spoken = format
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        if cleans {
            // The session's mode alone does not do it: the agent would hear itself, and answer itself.
            do { try engine.inputNode.setVoiceProcessingEnabled(true) } catch {
                NSLog("Telenow: the phone does not take the agent's voice out of the microphone: \(error.localizedDescription)")
            }
        }
        listen()
        try engine.start()
        player.play()

        let center = NotificationCenter.default
        // Headphones come or go: the engine stands still, and the microphone may have another format.
        watched.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.goOn()
        })
        // A phone call has come between, and is over.
        watched.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            guard kind == .ended else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            self?.goOn()
        })
    }

    private func goOn() {
        one.lock()
        defer { one.unlock() }
        guard hears != nil else { return }
        engine.inputNode.removeTap(onBus: 0)
        listen()
        if !engine.isRunning { try? engine.start() }
        player.play()
    }

    private func listen() {
        // Only now: taking the agent's voice out may have changed it.
        let format = engine.inputNode.outputFormat(forBus: 0)
        // No microphone at all, as in some simulators: the engine would stop the app.
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, rate, hears] buffer, _ in
            guard let self, !self.muted, let samples = buffer.floatChannelData?[0] else { return }
            let all = UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))
            let heard = Sound.at(rate, all, from: format.sampleRate)
            if !heard.isEmpty { hears?(heard) }
        }
    }

    /// `samples` have the rate that `start` was given.
    func say(_ samples: [Int16]) {
        one.lock()
        defer { one.unlock() }
        guard let spoken, !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: spoken, frameCapacity: AVAudioFrameCount(samples.count)),
              let to = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (i, sample) in samples.enumerated() { to[i] = Float(sample) / 32768 }
        player.scheduleBuffer(buffer, completionHandler: nil)
    }

    /// The user interrupts: at once, and nothing more of it.
    func hush() {
        one.lock()
        defer { one.unlock() }
        guard spoken != nil else { return }
        player.stop()
        if engine.isRunning { player.play() }
    }

    func stop() {
        one.lock()
        defer { one.unlock() }
        guard spoken != nil else { return }
        watched.forEach(NotificationCenter.default.removeObserver)
        watched = []
        hears = nil
        spoken = nil
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        engine.disconnectNodeOutput(player)
        engine.detach(player)
        // The music that was on goes on.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func at(_ rate: Int, _ samples: UnsafeBufferPointer<Float>, from: Double) -> [Int16] {
        let step = from / Double(rate)
        let count = Int(Double(samples.count) / step)
        return (0..<max(0, count)).map { i in
            let place = Double(i) * step
            let first = Int(place)
            let between = Float(place - Double(first))
            let value = samples[first] * (1 - between) + samples[min(first + 1, samples.count - 1)] * between
            return Int16(max(-1, min(1, value)) * 32767)
        }
    }
}
#endif
