import Flutter
import UIKit
import AVFoundation
import MediaPlayer
import CarPlay

@main
@objc class AppDelegate: FlutterAppDelegate {
  static weak var shared: AppDelegate?

  var carplayChannel: FlutterMethodChannel?
  var speechAudioChannel: FlutterMethodChannel?
  var volumeChannel: FlutterMethodChannel?

  private weak var boundMessenger: FlutterBinaryMessenger?
  private var isVoiceListeningRequested: Bool = false
  private var isAppInBackground: Bool = false
  private var isInterruptedByExternalAudio: Bool = false
  private var audioSessionRetryGeneration: Int = 0
  private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
  private var observersRegistered: Bool = false

  func isCarPlayConnected() -> Bool {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    if outputs.contains(where: { $0.portType == .carAudio }) {
      return true
    }
    for scene in UIApplication.shared.connectedScenes {
      if scene is CPTemplateApplicationScene {
        return true
      }
    }
    return false
  }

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

  /// Ensures AVAudioSession uses pure `.playback` (WITHOUT `.mixWithOthers`) whenever playing music
  /// or connected to CarPlay so iOS grants Now Playing ownership, CarPlay mini-player bar button,
  /// artwork/title display, and Next/Previous/Play/Pause remote commands.
  func configureAudioSession(voiceActive: Bool) {
    let session = AVAudioSession.sharedInstance()
    let useVoiceCategory = voiceActive && !isAppInBackground && !isCarPlayConnected()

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
        // CRITICAL FOR CARPLAY & LOCK SCREEN:
        // Pure `.playback` with empty options (`[]`, NEVER `.mixWithOthers`) is required by iOS
        // to make Aruvi the active Now Playing app for CPNowPlayingTemplate & MPRemoteCommandCenter.
        if session.category != .playback || !session.categoryOptions.isEmpty {
          try session.setCategory(.playback, mode: .default, options: [])
        }
        try session.setActive(true)
        DispatchQueue.main.async {
          UIApplication.shared.beginReceivingRemoteControlEvents()
        }
      }
    } catch {
      if !useVoiceCategory {
        // Retry pure `.playback` without `.mixWithOthers` so Now Playing ownership is never lost
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        DispatchQueue.main.async {
          UIApplication.shared.beginReceivingRemoteControlEvents()
        }
      } else {
        try? session.setCategory(
          .playAndRecord,
          mode: .default,
          options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP, .allowAirPlay, .mixWithOthers]
        )
        try? session.setActive(true)
      }
    }
  }

  func activatePlaybackAudioSessionForCarPlay() {
    isInterruptedByExternalAudio = false
    isVoiceListeningRequested = false
    configureAudioSession(voiceActive: false)
  }

  /// Re-asserts AVAudioSession across async `SpeechToTextPlugin` teardown callbacks (`stopCurrentListen`)
  /// and notifies Dart so `AudioService` can re-assert `AVQueuePlayer.rate`.
  /// Never steals AVAudioSession back if an external audio app (e.g. Spotify) interrupted Aruvi.
  private func enforceAudioSessionWithRetries(voiceActive: Bool, notifyFlutter: Bool = true) {
    guard !isInterruptedByExternalAudio else { return }
    ensureFlutterChannels()
    audioSessionRetryGeneration += 1
    let currentGen = audioSessionRetryGeneration

    configureAudioSession(voiceActive: voiceActive)
    if notifyFlutter {
      speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
    }

    let delays: [TimeInterval] = [0.12, 0.35, 0.70]
    for delay in delays {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
        guard let self = self else { return }
        guard !self.isInterruptedByExternalAudio && self.audioSessionRetryGeneration == currentGen else {
          return
        }
        let effectiveVoice = self.isVoiceListeningRequested && !self.isAppInBackground && !self.isCarPlayConnected()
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

  func findSceneFlutterViewController() -> FlutterViewController? {
    if let root = window?.rootViewController as? FlutterViewController {
      return root
    }
    for scene in UIApplication.shared.connectedScenes {
      if let windowScene = scene as? UIWindowScene {
        for win in windowScene.windows {
          if let flutterVC = win.rootViewController as? FlutterViewController {
            return flutterVC
          }
          if let rootVC = win.rootViewController {
            for child in rootVC.children {
              if let flutterVC = child as? FlutterViewController {
                return flutterVC
              }
            }
          }
        }
      }
    }
    return nil
  }

  @discardableResult
  func ensureFlutterChannels() -> FlutterBinaryMessenger? {
    var messenger: FlutterBinaryMessenger? = findSceneFlutterViewController()?.binaryMessenger
    if messenger == nil {
      messenger = self.registrar(forPlugin: "AruviNativeBridge")?.messenger()
    }
    guard let resolvedMessenger = messenger else {
      return nil
    }

    if boundMessenger === resolvedMessenger && speechAudioChannel != nil && carplayChannel != nil {
      return resolvedMessenger
    }
    boundMessenger = resolvedMessenger

    let cpChannel = FlutterMethodChannel(
      name: "com.saalai.salaimusicapp/carplay",
      binaryMessenger: resolvedMessenger
    )
    carplayChannel = cpChannel

    let spChannel = FlutterMethodChannel(
      name: "com.saalai.salaimusicapp/speech_audio",
      binaryMessenger: resolvedMessenger
    )
    speechAudioChannel = spChannel

    spChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      switch call.method {
      case "isEarPodConnected":
        result(self.isEarPodOrHeadsetConnected())
      case "muteBeep":
        self.isVoiceListeningRequested = true
        self.configureAudioSession(voiceActive: !self.isAppInBackground && !self.isCarPlayConnected())
        result(true)
      case "unmuteBeep":
        self.isVoiceListeningRequested = false
        self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
        result(true)
      case "ensureAudioSession":
        var userInitiatedPlay = false
        if let args = call.arguments as? [String: Any] {
          if let voiceActive = args["voiceActive"] as? Bool {
            self.isVoiceListeningRequested = voiceActive
          }
          if let inBackground = args["inBackground"] as? Bool {
            self.isAppInBackground = inBackground
          }
          if let initiated = args["userInitiatedPlay"] as? Bool {
            userInitiatedPlay = initiated
          }
        }
        if userInitiatedPlay {
          self.isInterruptedByExternalAudio = false
          // Activate pure `.playback` (WITHOUT `.mixWithOthers`) first so any background audio app
          // (such as Spotify or Apple Music) is interrupted and stops immediately when Aruvi plays.
          let session = AVAudioSession.sharedInstance()
          try? session.setCategory(.playback, mode: .default, options: [])
          try? session.setActive(true)
        }
        self.enforceAudioSessionWithRetries(
          voiceActive: self.isVoiceListeningRequested && !self.isAppInBackground && !self.isCarPlayConnected(),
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
        self.enforceAudioSessionWithRetries(
          voiceActive: self.isVoiceListeningRequested && !self.isCarPlayConnected(),
          notifyFlutter: true
        )
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    return resolvedMessenger
  }

  private func registerSystemObserversIfNeeded() {
    if observersRegistered { return }
    observersRegistered = true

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
      selector: #selector(handleAppWillResignActive(_:)),
      name: UIApplication.willResignActiveNotification,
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
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleSceneDidActivate(_:)),
      name: UIScene.didActivateNotification,
      object: nil
    )
  }

  @objc private func handleSceneDidActivate(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.ensureFlutterChannels()
      if self.isCarPlayConnected() && !self.isInterruptedByExternalAudio {
        self.activatePlaybackAudioSessionForCarPlay()
      }
    }
  }

  @objc private func handleAudioRouteChange(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.ensureFlutterChannels()
      let connected = self.isEarPodOrHeadsetConnected()
      self.speechAudioChannel?.invokeMethod("onEarPodStateChanged", arguments: connected)
      guard !self.isInterruptedByExternalAudio else { return }
      self.configureAudioSession(
        voiceActive: self.isVoiceListeningRequested && !self.isAppInBackground && !self.isCarPlayConnected()
      )
      self.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
    }
  }

  @objc private func handleAudioInterruption(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.ensureFlutterChannels()

      if notification.name == AVAudioSession.mediaServicesWereResetNotification {
        if !self.isInterruptedByExternalAudio {
          self.enforceAudioSessionWithRetries(
            voiceActive: self.isVoiceListeningRequested && !self.isAppInBackground && !self.isCarPlayConnected(),
            notifyFlutter: true
          )
        }
        return
      }

      guard let userInfo = notification.userInfo,
            let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
        return
      }

      switch type {
      case .began:
        if #available(iOS 14.5, *),
           let reasonVal = userInfo[AVAudioSessionInterruptionReasonKey] as? UInt,
           let reason = AVAudioSession.InterruptionReason(rawValue: reasonVal),
           reason == .appWasSuspended {
          return
        }
        // External app (e.g. Spotify, YouTube, Apple Music, Phone Call) took over audio:
        // cancel all retry timers immediately and tell Dart AudioService to pause!
        self.isInterruptedByExternalAudio = true
        self.audioSessionRetryGeneration += 1
        self.speechAudioChannel?.invokeMethod("onExternalAudioInterruptionBegan", arguments: nil)

      case .ended:
        var shouldResume = false
        if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
          let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
          shouldResume = options.contains(.shouldResume)
        }
        if shouldResume {
          self.isInterruptedByExternalAudio = false
          self.enforceAudioSessionWithRetries(
            voiceActive: self.isVoiceListeningRequested && !self.isAppInBackground && !self.isCarPlayConnected(),
            notifyFlutter: false
          )
        }
        self.speechAudioChannel?.invokeMethod(
          "onExternalAudioInterruptionEnded",
          arguments: ["shouldResume": shouldResume]
        )

      @unknown default:
        break
      }
    }
  }

  @objc private func handleAppWillResignActive(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      // Switch out of `.mixWithOthers` as soon as user swipes out of Aruvi so starting Spotify
      // always triggers a clean non-mixable `AVAudioSession.InterruptionType.began` to Aruvi.
      guard !self.isInterruptedByExternalAudio else { return }
      self.configureAudioSession(voiceActive: false)
    }
  }

  @objc private func handleAppDidEnterBackground(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.isAppInBackground = true
      self.isVoiceListeningRequested = false
      guard !self.isInterruptedByExternalAudio else { return }
      self.beginTemporaryBackgroundTask()
      self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
      let expectedGen = self.audioSessionRetryGeneration
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
        guard let self = self else { return }
        if self.isAppInBackground && !self.isInterruptedByExternalAudio && self.audioSessionRetryGeneration == expectedGen {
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
      self.ensureFlutterChannels()
      guard !self.isInterruptedByExternalAudio else { return }
      self.enforceAudioSessionWithRetries(
        voiceActive: self.isVoiceListeningRequested && !self.isCarPlayConnected(),
        notifyFlutter: true
      )
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AppDelegate.shared = self

    // Start in pure `.playback` (NO `.mixWithOthers`) so Lock Screen, Control Center, and CarPlay
    // immediately recognize Aruvi as a Now Playing audio app.
    configureAudioSession(voiceActive: false)
    UIApplication.shared.beginReceivingRemoteControlEvents()

    GeneratedPluginRegistrant.register(with: self)

    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)

    registerSystemObserversIfNeeded()
    ensureFlutterChannels()

    return result
  }
}
