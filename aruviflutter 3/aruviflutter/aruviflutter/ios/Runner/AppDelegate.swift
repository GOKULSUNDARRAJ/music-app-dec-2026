import Flutter
import UIKit
import AVFoundation
import MediaPlayer
import CarPlay
import Speech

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
  private var isConfiguringAudioSession: Bool = false
  private var lastReportedEarPodConnected: Bool? = nil
  private var audioSessionRetryGeneration: Int = 0
  private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
  private var observersRegistered: Bool = false

  // Native non-blocking iOS Ambient Speech Engine (avoids speech_to_text main-thread & Bluetooth HFP lockups)
  private let speechWorkQueue = DispatchQueue(label: "com.aruvi.ios.ambientSpeech", qos: .userInitiated)
  private var ambientSpeechDesired: Bool = false
  private var ambientSpeechLocaleId: String? = nil
  private var ambientSpeechGeneration: Int = 0
  private var ambientAudioEngine: AVAudioEngine?
  private var ambientSpeechRecognizer: SFSpeechRecognizer?
  private var ambientRecognitionRequest: SFSpeechAudioBufferRecognitionRequest?
  private var ambientRecognitionTask: SFSpeechRecognitionTask?
  private var ambientRotationWorkItem: DispatchWorkItem?
  private var ambientRestartWorkItem: DispatchWorkItem?
  private var lastDispatchedTranscript: String = ""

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

  /// Configures AVAudioSession without redundant `setCategory` calls or `.allowBluetooth` HFP profile thrashing.
  /// - When `voiceActive` is true in foreground (non-CarPlay): uses `.playAndRecord` with `.allowBluetoothA2DP`
  ///   so Bluetooth EarPods/AirPods stay in smooth stereo A2DP while capturing voice commands without freezing.
  /// - Otherwise: uses pure `.playback` so Lock Screen, Control Center, and CarPlay work uninterrupted.
  func configureAudioSession(voiceActive: Bool, forceReactivate: Bool = false) {
    if isConfiguringAudioSession { return }
    isConfiguringAudioSession = true
    defer { isConfiguringAudioSession = false }

    let session = AVAudioSession.sharedInstance()
    let useVoiceCategory = voiceActive && !isAppInBackground && !isCarPlayConnected()

    if useVoiceCategory {
      let desiredOptions: AVAudioSession.CategoryOptions = [
        .defaultToSpeaker,
        .allowBluetoothA2DP,
        .allowAirPlay,
        .mixWithOthers
      ]
      let alreadyConfigured =
        session.category == .playAndRecord &&
        session.mode == .default &&
        session.categoryOptions == desiredOptions

      if !alreadyConfigured {
        try? session.setCategory(.playAndRecord, mode: .default, options: desiredOptions)
      }
      if !alreadyConfigured || forceReactivate {
        try? session.setActive(true)
      }
    } else {
      let alreadyPlayback =
        session.category == .playback &&
        session.mode == .default &&
        session.categoryOptions.isEmpty

      if !alreadyPlayback || forceReactivate {
        try? session.overrideOutputAudioPort(.none)
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
      }
      DispatchQueue.main.async {
        UIApplication.shared.beginReceivingRemoteControlEvents()
      }
    }
  }

  func activatePlaybackAudioSessionForCarPlay() {
    isInterruptedByExternalAudio = false
    isVoiceListeningRequested = false
    stopIosAmbientEngineAsync(keepVoiceSession: false)
    configureAudioSession(voiceActive: false, forceReactivate: true)
  }

  /// Lightweight recovery helper: never runs timer loops when `voiceActive` is true,
  /// and runs at most one follow-up check when recovering `.playback` after modal `VoiceSearchSheet` teardown.
  private func enforceAudioSessionWithRetries(voiceActive: Bool, notifyFlutter: Bool = true) {
    guard !isInterruptedByExternalAudio else { return }
    ensureFlutterChannels()
    audioSessionRetryGeneration += 1
    let currentGen = audioSessionRetryGeneration

    configureAudioSession(voiceActive: voiceActive, forceReactivate: !voiceActive)
    if notifyFlutter {
      DispatchQueue.main.async { [weak self] in
        self?.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
      }
    }

    // Only run a single delayed check when restoring pure `.playback` (e.g. after VoiceSearchSheet closes)
    guard !voiceActive else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
      guard let self = self else { return }
      guard !self.isInterruptedByExternalAudio && self.audioSessionRetryGeneration == currentGen else {
        return
      }
      let effectiveVoice = (self.isVoiceListeningRequested || self.ambientSpeechDesired) && !self.isAppInBackground && !self.isCarPlayConnected()
      if !effectiveVoice {
        self.configureAudioSession(voiceActive: false, forceReactivate: true)
        if notifyFlutter {
          self.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
        }
      }
    }
  }

  // MARK: - Native Non-Blocking iOS Hands-Free Ambient Speech Engine

  private func startIosAmbientEngineAsync(localeId: String?) {
    ambientSpeechDesired = true
    isVoiceListeningRequested = true
    if let loc = localeId, !loc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      ambientSpeechLocaleId = loc
    }

    requestSpeechAndMicPermissionsIfNeeded { [weak self] granted in
      guard let self = self else { return }
      if !granted {
        self.ambientSpeechDesired = false
        self.isVoiceListeningRequested = false
        DispatchQueue.main.async {
          self.speechAudioChannel?.invokeMethod("onIosSpeechPermissionDenied", arguments: nil)
        }
        return
      }

      self.speechWorkQueue.async { [weak self] in
        self?.startOrRotateAmbientSessionOnQueue()
      }
    }
  }

  private func requestSpeechAndMicPermissionsIfNeeded(completion: @escaping (Bool) -> Void) {
    let speechStatus = SFSpeechRecognizer.authorizationStatus()
    let checkMic: () -> Void = {
      let recordPerm = AVAudioSession.sharedInstance().recordPermission
      switch recordPerm {
      case .granted:
        completion(true)
      case .undetermined:
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
          completion(granted)
        }
      case .denied:
        completion(false)
      @unknown default:
        completion(false)
      }
    }

    switch speechStatus {
    case .authorized:
      checkMic()
    case .notDetermined:
      SFSpeechRecognizer.requestAuthorization { status in
        if status == .authorized {
          checkMic()
        } else {
          completion(false)
        }
      }
    case .denied, .restricted:
      completion(false)
    @unknown default:
      completion(false)
    }
  }

  private func startOrRotateAmbientSessionOnQueue() {
    guard ambientSpeechDesired, !isAppInBackground, !isInterruptedByExternalAudio, !isCarPlayConnected() else {
      teardownAmbientEngineOnQueue(keepVoiceSession: false)
      return
    }

    ambientRotationWorkItem?.cancel()
    ambientRestartWorkItem?.cancel()

    // Tear down any previous recognition task/tap WITHOUT deactivating AVAudioSession
    teardownAmbientEngineOnQueue(keepVoiceSession: true)

    ambientSpeechGeneration += 1
    let gen = ambientSpeechGeneration
    lastDispatchedTranscript = ""

    configureAudioSession(voiceActive: true, forceReactivate: false)

    let targetLocale: Locale
    if let locStr = ambientSpeechLocaleId, !locStr.isEmpty {
      targetLocale = Locale(identifier: locStr)
    } else {
      targetLocale = Locale.current
    }

    let recognizer = SFSpeechRecognizer(locale: targetLocale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-GB")) ?? SFSpeechRecognizer()
    guard let activeRecognizer = recognizer, activeRecognizer.isAvailable else {
      scheduleAmbientRestartOnQueue(after: 1.5, expectedGen: gen)
      return
    }
    ambientSpeechRecognizer = activeRecognizer

    let engine = AVAudioEngine()
    let inputNode = engine.inputNode
    let hwFormat = inputNode.outputFormat(forBus: 0)
    guard hwFormat.channelCount > 0 && hwFormat.sampleRate > 0 else {
      scheduleAmbientRestartOnQueue(after: 1.2, expectedGen: gen)
      return
    }

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.taskHint = .dictation
    if #available(iOS 16.0, *) {
      request.addsPunctuation = false
    }

    inputNode.removeTap(onBus: 0)
    // Pass `format: nil` so AVAudioEngine automatically uses the hardware bus native format (never crashes on Bluetooth route transitions)
    inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
      request.append(buffer)
    }

    do {
      engine.prepare()
      try engine.start()
    } catch {
      inputNode.removeTap(onBus: 0)
      scheduleAmbientRestartOnQueue(after: 1.5, expectedGen: gen)
      return
    }

    ambientAudioEngine = engine
    ambientRecognitionRequest = request

    DispatchQueue.main.async { [weak self] in
      self?.speechAudioChannel?.invokeMethod("onIosSpeechStatus", arguments: "listening")
    }

    ambientRecognitionTask = activeRecognizer.recognitionTask(with: request) { [weak self] result, error in
      guard let self = self else { return }
      self.speechWorkQueue.async { [weak self] in
        guard let self = self, self.ambientSpeechGeneration == gen, self.ambientSpeechDesired else { return }

        if let res = result {
          let words = res.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
          let isFinal = res.isFinal
          if !words.isEmpty && (words != self.lastDispatchedTranscript || isFinal) {
            self.lastDispatchedTranscript = words
            DispatchQueue.main.async { [weak self] in
              self?.speechAudioChannel?.invokeMethod(
                "onIosSpeechResult",
                arguments: ["words": words, "isFinal": isFinal]
              )
            }
          }
          if isFinal {
            self.scheduleAmbientRestartOnQueue(after: 0.35, expectedGen: gen)
            return
          }
        }

        if error != nil {
          self.scheduleAmbientRestartOnQueue(after: 0.65, expectedGen: gen)
        }
      }
    }

    // Apple caps single SFSpeechRecognitionTask sessions at ~60s; rotate seamlessly at 52s without touching AVAudioSession
    let rotateItem = DispatchWorkItem { [weak self] in
      guard let self = self, self.ambientSpeechGeneration == gen, self.ambientSpeechDesired else { return }
      self.startOrRotateAmbientSessionOnQueue()
    }
    ambientRotationWorkItem = rotateItem
    speechWorkQueue.asyncAfter(deadline: .now() + 52.0, execute: rotateItem)
  }

  private func scheduleAmbientRestartOnQueue(after delaySec: TimeInterval, expectedGen: Int) {
    ambientRestartWorkItem?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self = self else { return }
      guard self.ambientSpeechDesired && !self.isAppInBackground && !self.isInterruptedByExternalAudio else { return }
      guard self.ambientSpeechGeneration == expectedGen else { return }
      self.startOrRotateAmbientSessionOnQueue()
    }
    ambientRestartWorkItem = item
    speechWorkQueue.asyncAfter(deadline: .now() + delaySec, execute: item)
  }

  private func teardownAmbientEngineOnQueue(keepVoiceSession: Bool) {
    ambientRotationWorkItem?.cancel()
    ambientRotationWorkItem = nil
    ambientRestartWorkItem?.cancel()
    ambientRestartWorkItem = nil

    if let engine = ambientAudioEngine {
      if engine.isRunning {
        engine.stop()
      }
      engine.inputNode.removeTap(onBus: 0)
    }
    ambientAudioEngine = nil

    ambientRecognitionRequest?.endAudio()
    ambientRecognitionRequest = nil

    ambientRecognitionTask?.cancel()
    ambientRecognitionTask = nil

    if !keepVoiceSession {
      isVoiceListeningRequested = false
      if !isInterruptedByExternalAudio {
        configureAudioSession(voiceActive: false, forceReactivate: false)
      }
      DispatchQueue.main.async { [weak self] in
        self?.speechAudioChannel?.invokeMethod("onIosSpeechStatus", arguments: "notListening")
      }
    }
  }

  private func stopIosAmbientEngineAsync(keepVoiceSession: Bool) {
    ambientSpeechDesired = false
    if !keepVoiceSession {
      isVoiceListeningRequested = false
    }
    speechWorkQueue.async { [weak self] in
      guard let self = self else { return }
      self.ambientSpeechGeneration += 1
      self.teardownAmbientEngineOnQueue(keepVoiceSession: keepVoiceSession)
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
        let connected = self.isEarPodOrHeadsetConnected()
        self.lastReportedEarPodConnected = connected
        result(connected)
      case "startIosAmbientListening":
        var localeId: String? = nil
        if let args = call.arguments as? [String: Any] {
          localeId = args["localeId"] as? String
        }
        self.startIosAmbientEngineAsync(localeId: localeId)
        result(true)
      case "stopIosAmbientListening":
        var keepVoiceSession = false
        if let args = call.arguments as? [String: Any], let keep = args["keepVoiceSession"] as? Bool {
          keepVoiceSession = keep
        }
        self.stopIosAmbientEngineAsync(keepVoiceSession: keepVoiceSession)
        result(true)
      case "muteBeep":
        self.isVoiceListeningRequested = true
        self.configureAudioSession(voiceActive: !self.isAppInBackground && !self.isCarPlayConnected())
        result(true)
      case "unmuteBeep":
        self.isVoiceListeningRequested = false
        if !self.ambientSpeechDesired {
          self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
        }
        result(true)
      case "ensureAudioSession":
        var userInitiatedPlay = false
        if let args = call.arguments as? [String: Any] {
          if let voiceActive = args["voiceActive"] as? Bool {
            self.isVoiceListeningRequested = voiceActive || self.ambientSpeechDesired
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
          if !self.ambientSpeechDesired {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .default, options: [])
            try? session.setActive(true)
          }
        }
        let effectiveVoice = (self.isVoiceListeningRequested || self.ambientSpeechDesired) && !self.isAppInBackground && !self.isCarPlayConnected()
        self.enforceAudioSessionWithRetries(
          voiceActive: effectiveVoice,
          notifyFlutter: !effectiveVoice
        )
        result(true)
      case "onAppBackgrounded":
        self.isAppInBackground = true
        self.stopIosAmbientEngineAsync(keepVoiceSession: false)
        self.beginTemporaryBackgroundTask()
        self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
        result(true)
      case "onAppForegrounded":
        self.isAppInBackground = false
        self.endTemporaryBackgroundTask()
        let effectiveVoice = (self.isVoiceListeningRequested || self.ambientSpeechDesired) && !self.isCarPlayConnected()
        self.configureAudioSession(voiceActive: effectiveVoice)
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
    // CRITICAL: Ignore synthetic `.categoryChange` / `.override` / `.routeConfigurationChange` notifications
    // caused by our own `setCategory` calls — reacting to them creates an infinite main-thread loop!
    if isConfiguringAudioSession { return }
    var isHardwarePlugOrUnplug = false
    if let reasonRaw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
       let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) {
      switch reason {
      case .newDeviceAvailable, .oldDeviceUnavailable:
        isHardwarePlugOrUnplug = true
      default:
        isHardwarePlugOrUnplug = false
      }
    }
    guard isHardwarePlugOrUnplug else { return }

    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.ensureFlutterChannels()
      let connected = self.isEarPodOrHeadsetConnected()
      if self.lastReportedEarPodConnected != connected {
        self.lastReportedEarPodConnected = connected
        self.speechAudioChannel?.invokeMethod("onEarPodStateChanged", arguments: connected)
      }
      guard !self.isInterruptedByExternalAudio else { return }
      let effectiveVoice = (self.isVoiceListeningRequested || self.ambientSpeechDesired) && !self.isAppInBackground && !self.isCarPlayConnected()
      self.configureAudioSession(voiceActive: effectiveVoice)
      if self.ambientSpeechDesired && !self.isAppInBackground {
        self.speechWorkQueue.async { [weak self] in
          self?.startOrRotateAmbientSessionOnQueue()
        }
      }
    }
  }

  @objc private func handleAudioInterruption(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.ensureFlutterChannels()

      if notification.name == AVAudioSession.mediaServicesWereResetNotification {
        if !self.isInterruptedByExternalAudio {
          let effectiveVoice = (self.isVoiceListeningRequested || self.ambientSpeechDesired) && !self.isAppInBackground && !self.isCarPlayConnected()
          self.configureAudioSession(voiceActive: effectiveVoice, forceReactivate: true)
          if self.ambientSpeechDesired && !self.isAppInBackground {
            self.speechWorkQueue.async { [weak self] in
              self?.startOrRotateAmbientSessionOnQueue()
            }
          }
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
        self.isInterruptedByExternalAudio = true
        self.audioSessionRetryGeneration += 1
        self.stopIosAmbientEngineAsync(keepVoiceSession: false)
        self.speechAudioChannel?.invokeMethod("onExternalAudioInterruptionBegan", arguments: nil)

      case .ended:
        var shouldResume = false
        if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
          let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
          shouldResume = options.contains(.shouldResume)
        }
        if shouldResume {
          self.isInterruptedByExternalAudio = false
          let effectiveVoice = (self.isVoiceListeningRequested || self.ambientSpeechDesired) && !self.isAppInBackground && !self.isCarPlayConnected()
          self.configureAudioSession(voiceActive: effectiveVoice, forceReactivate: true)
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
      guard !self.isInterruptedByExternalAudio else { return }
      if !self.ambientSpeechDesired {
        self.configureAudioSession(voiceActive: false)
      }
    }
  }

  @objc private func handleAppDidEnterBackground(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.isAppInBackground = true
      self.stopIosAmbientEngineAsync(keepVoiceSession: false)
      guard !self.isInterruptedByExternalAudio else { return }
      self.beginTemporaryBackgroundTask()
      self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
        self?.endTemporaryBackgroundTask()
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
      let effectiveVoice = (self.isVoiceListeningRequested || self.ambientSpeechDesired) && !self.isCarPlayConnected()
      self.configureAudioSession(voiceActive: effectiveVoice)
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AppDelegate.shared = self

    // Start in pure `.playback` (NO `.mixWithOthers`) so Lock Screen, Control Center, and CarPlay
    // immediately recognize Aruvi as a Now Playing audio app.
    configureAudioSession(voiceActive: false, forceReactivate: true)
    UIApplication.shared.beginReceivingRemoteControlEvents()

    GeneratedPluginRegistrant.register(with: self)

    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)

    registerSystemObserversIfNeeded()
    ensureFlutterChannels()

    return result
  }
}
