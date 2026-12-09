import AVFoundation
import Flutter

/// Pauses and resumes another music app (Spotify, YouTube Music, Melon, …) on iOS, where Vinylo
/// cannot send it play/pause like earphones do (QA #47). It works the way a phone call does:
///
/// - `pauseOthers`: Vinylo takes the audio session without mixing and plays a moment of silence,
///   so iOS interrupts the app that was playing and it pauses itself.
/// - `resumeOthers`: Vinylo gives the session back with `notifyOthersOnDeactivation`, the "call
///   ended" signal. Apps that honour it start again; the Dart side checks with `isOtherAudioPlaying`
///   and opens the music app when nothing plays.
/// - `isOtherAudioPlaying`: some other app is making sound right now (which one is not known).
///
/// The silence plays only when the user taps pause; nothing keeps running in the background.
final class OtherAudioBridge {
  private static var instance: OtherAudioBridge?

  static func attach(messenger: FlutterBinaryMessenger) {
    let bridge = OtherAudioBridge()
    instance = bridge
    FlutterMethodChannel(name: "vinylo/other_audio", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in bridge.handle(call, result) }
  }

  private var player: AVAudioPlayer?
  private var holding = false

  private var session: AVAudioSession { AVAudioSession.sharedInstance() }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "pauseOthers":
      do {
        try pauseOthers()
        result(nil)
      } catch {
        result(FlutterError(code: "audio_session", message: "\(error)", details: nil))
      }
    case "resumeOthers":
      resumeOthers()
      result(nil)
    case "isOtherAudioPlaying":
      result(session.isOtherAudioPlaying)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func pauseOthers() throws {
    // .playback without .mixWithOthers: activating it interrupts whatever else is playing.
    try session.setCategory(.playback, mode: .default, options: [])
    try session.setActive(true)
    holding = true
    if player == nil { player = try AVAudioPlayer(data: Self.silence()) }
    player?.currentTime = 0
    player?.play()
  }

  private func resumeOthers() {
    player?.stop()
    guard holding else { return }
    holding = false
    // The interrupted app gets "interruption ended, should resume".
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
    // Back to iOS's default category so Vinylo's other sounds behave as before.
    try? session.setCategory(.soloAmbient)
  }

  /// Half a second of silence as a 16-bit mono WAV file.
  private static func silence(seconds: Double = 0.5, rate: Int = 44_100) -> Data {
    let samples = Int(Double(rate) * seconds)
    let dataBytes = samples * 2
    var d = Data()
    func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
    d.append("RIFF".data(using: .ascii)!)
    u32(36 + dataBytes)
    d.append("WAVE".data(using: .ascii)!)
    d.append("fmt ".data(using: .ascii)!)
    u32(16)
    u16(1) // PCM
    u16(1) // mono
    u32(rate)
    u32(rate * 2) // bytes per second
    u16(2) // block align
    u16(16) // bits per sample
    d.append("data".data(using: .ascii)!)
    u32(dataBytes)
    d.append(Data(count: dataBytes))
    return d
  }
}
