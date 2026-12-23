// What `src/index.ts` asks of an iPhone: its microphone and its loudspeaker (`Sound.swift`). `TelenowAudio.m` tells React
// Native of it. All of it runs on the main thread, one after the other.
import AVFoundation
import Foundation
import React

@objc(TelenowAudio)
class TelenowAudio: RCTEventEmitter {
  private let sound = Sound()
  private var playRate = 24_000.0
  /// The call that is on, or about to begin. Another one, or none, once the user has hung up.
  private var call = 0
  private var isOn = false
  /// The agent may speak before the user has allowed the microphone.
  private var waiting: [[Int16]] = []

  override func supportedEvents() -> [String]! { ["TelenowMicFrame", "TelenowAudioError"] }
  @objc override static func requiresMainQueueSetup() -> Bool { true }
  override var methodQueue: DispatchQueue { .main }

  /// The app is loaded anew.
  override func invalidate() {
    DispatchQueue.main.async { self.stop() }
    super.invalidate()
  }

  /// The engine of an iPhone does both at once: it starts with the microphone.
  @objc(startPlayback:)
  func startPlayback(_ rate: NSNumber) {
    stop()
    playRate = rate.doubleValue
  }

  /// The phone's voice processing does all three at once, so there is no gain to be had alone.
  @objc(startCapture:echoCancellation:noiseSuppression:autoGainControl:)
  func startCapture(_ rate: NSNumber, echoCancellation: Bool, noiseSuppression: Bool, autoGainControl: Bool) {
    call += 1
    let own = call
    sound.muted = false
    Sound.mayListen { [weak self] may in
      // The user may have hung up while they were asked: the microphone must not go on then.
      guard let self, self.call == own else { return }
      guard may else {
        return self.fails("The app may not use the microphone. The user can allow it in the settings of the phone.")
      }
      do {
        try self.sound.start(playRate: self.playRate, listenRate: rate.intValue, cleans: echoCancellation || noiseSuppression) { [weak self] samples in
          self?.sendEvent(withName: "TelenowMicFrame", body: samples.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString())
        }
        self.isOn = true
        self.waiting.forEach(self.sound.say)
        self.waiting = []
      } catch {
        self.fails(error.localizedDescription)
      }
    }
  }

  private func fails(_ why: String) {
    stop()
    sendEvent(withName: "TelenowAudioError", body: why)
  }

  @objc(playPcm:rate:)
  func playPcm(_ b64: String, rate: NSNumber) {
    guard let data = Data(base64Encoded: b64) else { return }
    // iPhones, like the wire, have the low byte first.
    var samples = [Int16](repeating: 0, count: data.count / 2)
    _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0) }
    let voice = resample(samples, from: rate.doubleValue, to: playRate)
    if isOn { sound.say(voice) } else { waiting.append(voice) }
  }

  /// The user interrupts.
  @objc func clearPlayback() {
    waiting = []
    sound.hush()
  }

  @objc(setMuted:)
  func setMuted(_ muted: Bool) { sound.muted = muted }

  @objc func stop() {
    call += 1
    isOn = false
    waiting = []
    sound.stop()
  }

  private func resample(_ samples: [Int16], from: Double, to: Double) -> [Int16] {
    guard from > 0, from != to, !samples.isEmpty else { return samples }
    let step = from / to, last = samples.count - 1
    let count = max(1, Int(Double(samples.count) / step))
    var voice = [Int16](repeating: 0, count: count)
    for i in 0..<count {
      let place = Double(i) * step
      let first = min(Int(place), last)
      let one = Double(samples[first]), next = Double(samples[min(first + 1, last)])
      let between = min(1, place - Double(first))
      voice[i] = Int16(one + (next - one) * between)
    }
    return voice
  }
}
