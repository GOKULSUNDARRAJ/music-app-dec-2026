import Flutter
import UIKit
import AVFoundation
import MediaPlayer

@main
@objc class AppDelegate: FlutterAppDelegate {
  var carplayChannel: FlutterMethodChannel?
  var speechAudioChannel: FlutterMethodChannel?
  var volumeChannel: FlutterMethodChannel?

  private var isVoiceListeningRequested: Bool = false
  private var isAppInBackground: Bool = false
  private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid

  private func isEarPodOrHeadsetConnected() -> Bool {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    for port in outputs {
      switch port.portType {
      case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .headsetMic, .usbAudio, .airPlay, .carAudio:
        return true
      default:
        continue
      }
    }
    return false
  }

  /// Ensures AVAudioSession is never left in `.soloAmbient` or deactivated (`setActive(false)`)
  /// after `speech_to_text` stops or when the app enters the background.
  private func configureAudioSession(voiceActive: Bool) {
    let session = AVAudioSession.sharedInstance()
    let useVoiceCategory = voiceActive && !isAppInBackground

    do {
      if useVoiceCategory {
        let desiredOptions: AVAudioSession.CategoryOptions = [
          .defaultToSpeaker,
          .allowBluetooth,
          .allowBluetoothA2DP,
          .allowAirPlay,
          .mixWithOthers
        ]
        if session.category != .playAndRecord ||
            !session.categoryOptions.contains(.defaultToSpeaker) ||
            !session.categoryOptions.contains(.mixWithOthers) {
          try session.setCategory(.playAndRecord, mode: .default, options: desiredOptions)
        }
        try session.setActive(true)
        if !isEarPodOrHeadsetConnected() {
          try? session.overrideOutputAudioPort(.speaker)
        }
      } else {
        // Pure playback category guarantees background audio playback, Lock Screen / Control Center Now Playing,
        // full A2DP/speaker fidelity, and plays even when the physical iPhone Ring/Silent switch is on Silent.
        if session.category != .playback {
          try session.setCategory(.playback, mode: .default, options: [])
        }
        try session.setActive(true)
      }
    } catch {
      // Fallback: if `.playback` without options failed because another audio engine tap is still closing,
      // force `.playAndRecord` with `.defaultToSpeaker` and `.mixWithOthers` + `setActive(true)`
      do {
        try session.setCategory(
          .playAndRecord,
          mode: .default,
          options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP, .allowAirPlay, .mixWithOthers]
        )
        try session.setActive(true)
        if !isEarPodOrHeadsetConnected() {
          try? session.overrideOutputAudioPort(.speaker)
        }
      } catch {
        try? session.setActive(true)
      }
    }
  }

  /// Re-asserts AVAudioSession across async `SpeechToTextPlugin` teardown callbacks (`stopCurrentListen`)
  /// and notifies Dart so `AudioService` can re-assert `AVQueuePlayer.rate`.
  private func enforceAudioSessionWithRetries(voiceActive: Bool, notifyFlutter: Bool = true) {
    configureAudioSession(voiceActive: voiceActive)
    if notifyFlutter {
      speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
    }

    let delays: [TimeInterval] = [0.12, 0.35, 0.70]
    for delay in delays {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
        guard let self = self else { return }
        let effectiveVoice = self.isVoiceListeningRequested && !self.isAppInBackground
        self.configureAudioSession(voiceActive: effectiveVoice)
        if notifyFlutter {
          self.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
        }
      }
    }
  }

  private func beginTemporaryBackgroundTask() {
    endTemporaryBackgroundTask()
    backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "AruviAudioSessionTransition") { [weak self] in
      self?.endTemporaryBackgroundTask()
    }
  }

  private func endTemporaryBackgroundTask() {
    if backgroundTaskId != .invalid {
      UIApplication.shared.endBackgroundTask(backgroundTaskId)
      backgroundTaskId = .invalid
    }
  }

  @objc private func handleAudioRouteChange(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      let connected = self.isEarPodOrHeadsetConnected()
      self.speechAudioChannel?.invokeMethod("onEarPodStateChanged", arguments: connected)
      self.configureAudioSession(voiceActive: self.isVoiceListeningRequested && !self.isAppInBackground)
      self.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
    }
  }

  @objc private func handleAudioInterruption(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.enforceAudioSessionWithRetries(
        voiceActive: self.isVoiceListeningRequested && !self.isAppInBackground,
        notifyFlutter: true
      )
    }
  }

  @objc private func handleAppDidEnterBackground(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.isAppInBackground = true
      self.beginTemporaryBackgroundTask()
      self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
        guard let self = self else { return }
        if self.isAppInBackground {
          self.configureAudioSession(voiceActive: false)
          self.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
        }
        self.endTemporaryBackgroundTask()
      }
    }
  }

  @objc private func handleAppDidBecomeActive(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.isAppInBackground = false
      self.endTemporaryBackgroundTask()
      self.enforceAudioSessionWithRetries(
        voiceActive: self.isVoiceListeningRequested,
        notifyFlutter: true
      )
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Configure AVAudioSession before plugins initialize so `SpeechToTextPlugin` never remembers `.soloAmbient`
    configureAudioSession(voiceActive: true)

    GeneratedPluginRegistrant.register(with: self)
    
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    
    if let controller = window?.rootViewController as? FlutterViewController {
      carplayChannel = FlutterMethodChannel(
        name: "com.saalai.salaimusicapp/carplay",
        binaryMessenger: controller.binaryMessenger
      )

      speechAudioChannel = FlutterMethodChannel(
        name: "com.saalai.salaimusicapp/speech_audio",
        binaryMessenger: controller.binaryMessenger
      )
      speechAudioChannel?.setMethodCallHandler { [weak self] call, result in
        guard let self = self else {
          result(false)
          return
        }
        switch call.method {
        case "isEarPodConnected":
          result(self.isEarPodOrHeadsetConnected())
        case "muteBeep":
          self.isVoiceListeningRequested = true
          self.configureAudioSession(voiceActive: !self.isAppInBackground)
          result(true)
        case "unmuteBeep":
          self.isVoiceListeningRequested = false
          self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
          result(true)
        case "ensureAudioSession":
          if let args = call.arguments as? [String: Any] {
            if let voiceActive = args["voiceActive"] as? Bool {
              self.isVoiceListeningRequested = voiceActive
            }
            if let inBackground = args["inBackground"] as? Bool {
              self.isAppInBackground = inBackground
            }
          }
          self.enforceAudioSessionWithRetries(
            voiceActive: self.isVoiceListeningRequested && !self.isAppInBackground,
            notifyFlutter: true
          )
          result(true)
        case "onAppBackgrounded":
          self.isAppInBackground = true
          self.isVoiceListeningRequested = false
          self.beginTemporaryBackgroundTask()
          self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
          result(true)
        case "onAppForegrounded":
          self.isAppInBackground = false
          self.endTemporaryBackgroundTask()
          self.enforceAudioSessionWithRetries(voiceActive: self.isVoiceListeningRequested, notifyFlutter: true)
          result(true)
        default:
          result(FlutterMethodNotImplemented)
        }
      }

      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleAudioRouteChange(_:)),
        name: AVAudioSession.routeChangeNotification,
        object: nil
      )
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleAudioInterruption(_:)),
        name: AVAudioSession.interruptionNotification,
        object: nil
      )
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleAudioInterruption(_:)),
        name: AVAudioSession.mediaServicesWereResetNotification,
        object: nil
      )
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleAppDidEnterBackground(_:)),
        name: UIApplication.didEnterBackgroundNotification,
        object: nil
      )
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleAppDidBecomeActive(_:)),
        name: UIApplication.didBecomeActiveNotification,
        object: nil
      )
    }
    
    return result
  }
}
