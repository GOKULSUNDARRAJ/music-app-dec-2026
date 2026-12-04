import Flutter
import UIKit
import AVFoundation
import MediaPlayer
import CarPlay
import Speech
import CallKit

@main
@objc class AppDelegate: FlutterAppDelegate, CXCallObserverDelegate {
  static weak var shared: AppDelegate?

  var carplayChannel: FlutterMethodChannel?
  var speechAudioChannel: FlutterMethodChannel?
  var volumeChannel: FlutterMethodChannel?

  private weak var boundMessenger: FlutterBinaryMessenger?
  private let callObserver = CXCallObserver()
  private var isPhoneCallActive: Bool = false
  private var wasInterruptedDuringPhoneCall: Bool = false
  private var isAppInBackground: Bool = false
  private var isInterruptedByExternalAudio: Bool = false
  private var isConfiguringAudioSession: Bool = false
  private var lastReportedEarPodConnected: Bool? = nil
  private var audioSessionRetryGeneration: Int = 0
  private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
  private var observersRegistered: Bool = false

  // Native non-blocking iOS Speech Engine (used for BOTH Hands-Free Ambient Voice & Modal VoiceSearchSheet
  // so `speech_to_text` NEVER calls `AVAudioSession.setActive(false)` and NEVER silences music playback!)
  private let speechWorkQueue = DispatchQueue(label: "com.aruvi.ios.speechEngine", qos: .userInitiated)
  private var ambientSpeechDesired: Bool = false
  private var modalVoiceSearchActive: Bool = false
  private var speechLocaleId: String? = nil
  private var speechSessionGeneration: Int = 0
  private var speechAudioEngine: AVAudioEngine?
  private var speechRecognizer: SFSpeechRecognizer?
  private var speechRecognitionRequest: SFSpeechAudioBufferRecognitionRequest?
  private var speechRecognitionTask: SFSpeechRecognitionTask?
  private var ambientRotationWorkItem: DispatchWorkItem?
  private var ambientRestartWorkItem: DispatchWorkItem?
  private var modalSilenceWorkItem: DispatchWorkItem?
  private var lastDispatchedTranscript: String = ""

  private var isAnyVoiceActive: Bool {
    return (ambientSpeechDesired || modalVoiceSearchActive) && !isAppInBackground && !isCarPlayConnected()
  }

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

  /// Configures AVAudioSession without redundant `setCategory` calls, without `.allowBluetooth` HFP profile thrashing,
  /// and WITHOUT ever calling `setActive(false)`.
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
        if !isEarPodOrHeadsetConnected() {
          try? session.overrideOutputAudioPort(.speaker)
        }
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
    stopIosModalVoiceSearchAsync()
    stopIosAmbientEngineAsync(keepVoiceSession: false)
    configureAudioSession(voiceActive: false, forceReactivate: true)
  }

  private func enforceAudioSessionWithRetries(voiceActive: Bool, notifyFlutter: Bool = true) {
    guard !isInterruptedByExternalAudio else { return }
    ensureFlutterChannels()
    audioSessionRetryGeneration += 1
    let currentGen = audioSessionRetryGeneration

    configureAudioSession(voiceActive: voiceActive, forceReactivate: true)
    if notifyFlutter {
      DispatchQueue.main.async { [weak self] in
        self?.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
      }
    }

    guard !voiceActive else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
      guard let self = self else { return }
      guard !self.isInterruptedByExternalAudio && self.audioSessionRetryGeneration == currentGen else {
        return
      }
      if !self.isAnyVoiceActive {
        self.configureAudioSession(voiceActive: false, forceReactivate: true)
        if notifyFlutter {
          self.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
        }
      }
    }
  }

  // MARK: - Shared Permission Helper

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

  // MARK: - 1. Modal Voice Search (VoiceSearchSheet on iOS — never calls setActive(false)!)

  private func startIosModalVoiceSearchAsync(localeId: String?) {
    modalVoiceSearchActive = true
    if let loc = localeId, !loc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      speechLocaleId = loc
    }

    requestSpeechAndMicPermissionsIfNeeded { [weak self] granted in
      guard let self = self else { return }
      if !granted {
        self.modalVoiceSearchActive = false
        DispatchQueue.main.async {
          self.speechAudioChannel?.invokeMethod(
            "onIosModalVoiceError",
            arguments: "Microphone or Speech Recognition permission denied. Enable it in iPhone Settings."
          )
        }
        return
      }

      self.speechWorkQueue.async { [weak self] in
        self?.startModalSessionOnQueue()
      }
    }
  }

  private func startModalSessionOnQueue() {
    guard modalVoiceSearchActive, !isAppInBackground, !isCarPlayConnected() else {
      return
    }

    ambientRotationWorkItem?.cancel()
    ambientRestartWorkItem?.cancel()
    modalSilenceWorkItem?.cancel()
    teardownSpeechEngineOnlyOnQueue()

    speechSessionGeneration += 1
    let gen = speechSessionGeneration
    lastDispatchedTranscript = ""

    configureAudioSession(voiceActive: true, forceReactivate: true)

    let targetLocale: Locale = (speechLocaleId != nil && !speechLocaleId!.isEmpty)
      ? Locale(identifier: speechLocaleId!)
      : Locale.current

    let recognizer = SFSpeechRecognizer(locale: targetLocale)
      ?? SFSpeechRecognizer(locale: Locale(identifier: "en-GB"))
      ?? SFSpeechRecognizer()

    guard let activeRecognizer = recognizer, activeRecognizer.isAvailable else {
      modalVoiceSearchActive = false
      DispatchQueue.main.async { [weak self] in
        self?.speechAudioChannel?.invokeMethod("onIosModalVoiceError", arguments: "Speech recognizer currently unavailable.")
      }
      return
    }
    speechRecognizer = activeRecognizer

    let engine = AVAudioEngine()
    let inputNode = engine.inputNode
    let hwFormat = inputNode.outputFormat(forBus: 0)
    guard hwFormat.channelCount > 0 && hwFormat.sampleRate > 0 else {
      modalVoiceSearchActive = false
      DispatchQueue.main.async { [weak self] in
        self?.speechAudioChannel?.invokeMethod("onIosModalVoiceError", arguments: "Microphone input unavailable.")
      }
      return
    }

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.taskHint = .search
    if #available(iOS 16.0, *) {
      request.addsPunctuation = false
    }

    inputNode.removeTap(onBus: 0)
    inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
      request.append(buffer)
    }

    do {
      engine.prepare()
      try engine.start()
    } catch {
      inputNode.removeTap(onBus: 0)
      modalVoiceSearchActive = false
      DispatchQueue.main.async { [weak self] in
        self?.speechAudioChannel?.invokeMethod("onIosModalVoiceError", arguments: "Could not start microphone: \(error.localizedDescription)")
      }
      return
    }

    speechAudioEngine = engine
    speechRecognitionRequest = request

    DispatchQueue.main.async { [weak self] in
      self?.speechAudioChannel?.invokeMethod("onIosModalVoiceStatus", arguments: "listening")
    }

    // 25s max timeout for modal Voice Search
    let maxTimeoutItem = DispatchWorkItem { [weak self] in
      guard let self = self, self.speechSessionGeneration == gen, self.modalVoiceSearchActive else { return }
      self.finishModalSessionOnQueue(expectedGen: gen)
    }
    modalSilenceWorkItem = maxTimeoutItem
    speechWorkQueue.asyncAfter(deadline: .now() + 25.0, execute: maxTimeoutItem)

    speechRecognitionTask = activeRecognizer.recognitionTask(with: request) { [weak self] result, error in
      guard let self = self else { return }
      self.speechWorkQueue.async { [weak self] in
        guard let self = self, self.speechSessionGeneration == gen, self.modalVoiceSearchActive else { return }

        if let res = result {
          let words = res.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
          let isFinal = res.isFinal
          if !words.isEmpty && (words != self.lastDispatchedTranscript || isFinal) {
            self.lastDispatchedTranscript = words
            DispatchQueue.main.async { [weak self] in
              self?.speechAudioChannel?.invokeMethod(
                "onIosModalVoiceResult",
                arguments: ["words": words, "isFinal": isFinal]
              )
            }
          }
          if isFinal {
            self.finishModalSessionOnQueue(expectedGen: gen)
            return
          }
        }

        if error != nil {
          self.finishModalSessionOnQueue(expectedGen: gen)
        }
      }
    }
  }

  private func finishModalSessionOnQueue(expectedGen: Int) {
    guard speechSessionGeneration == expectedGen else { return }
    modalVoiceSearchActive = false
    modalSilenceWorkItem?.cancel()
    modalSilenceWorkItem = nil
    teardownSpeechEngineOnlyOnQueue()

    let resumeAmbient = ambientSpeechDesired && !isAppInBackground && !isInterruptedByExternalAudio && !isCarPlayConnected()
    configureAudioSession(voiceActive: resumeAmbient, forceReactivate: true)

    DispatchQueue.main.async { [weak self] in
      self?.speechAudioChannel?.invokeMethod("onIosModalVoiceStatus", arguments: "done")
      self?.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
    }

    if resumeAmbient {
      scheduleAmbientRestartOnQueue(after: 0.45, expectedGen: speechSessionGeneration)
    }
  }

  private func stopIosModalVoiceSearchAsync() {
    modalVoiceSearchActive = false
    speechWorkQueue.async { [weak self] in
      guard let self = self else { return }
      self.speechSessionGeneration += 1
      self.modalSilenceWorkItem?.cancel()
      self.modalSilenceWorkItem = nil
      self.teardownSpeechEngineOnlyOnQueue()

      let resumeAmbient = self.ambientSpeechDesired && !self.isAppInBackground && !self.isInterruptedByExternalAudio && !self.isCarPlayConnected()
      self.configureAudioSession(voiceActive: resumeAmbient, forceReactivate: true)

      DispatchQueue.main.async { [weak self] in
        self?.speechAudioChannel?.invokeMethod("onIosModalVoiceStatus", arguments: "notListening")
        self?.speechAudioChannel?.invokeMethod("onIosAudioSessionRestored", arguments: nil)
      }

      if resumeAmbient {
        self.scheduleAmbientRestartOnQueue(after: 0.5, expectedGen: self.speechSessionGeneration)
      }
    }
  }

  // MARK: - 2. Hands-Free Ambient Speech Engine

  private func startIosAmbientEngineAsync(localeId: String?) {
    ambientSpeechDesired = true
    if let loc = localeId, !loc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      speechLocaleId = loc
    }

    // If modal VoiceSearchSheet is currently open, wait until modal search finishes
    if modalVoiceSearchActive { return }

    requestSpeechAndMicPermissionsIfNeeded { [weak self] granted in
      guard let self = self else { return }
      if !granted {
        self.ambientSpeechDesired = false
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

  private func startOrRotateAmbientSessionOnQueue() {
    if modalVoiceSearchActive { return }
    guard ambientSpeechDesired, !isAppInBackground, !isInterruptedByExternalAudio, !isCarPlayConnected() else {
      teardownAmbientEngineOnQueue(keepVoiceSession: false)
      return
    }

    ambientRotationWorkItem?.cancel()
    ambientRestartWorkItem?.cancel()
    teardownSpeechEngineOnlyOnQueue()

    speechSessionGeneration += 1
    let gen = speechSessionGeneration
    lastDispatchedTranscript = ""

    configureAudioSession(voiceActive: true, forceReactivate: false)

    let targetLocale: Locale = (speechLocaleId != nil && !speechLocaleId!.isEmpty)
      ? Locale(identifier: speechLocaleId!)
      : Locale.current

    let recognizer = SFSpeechRecognizer(locale: targetLocale)
      ?? SFSpeechRecognizer(locale: Locale(identifier: "en-GB"))
      ?? SFSpeechRecognizer()
    guard let activeRecognizer = recognizer, activeRecognizer.isAvailable else {
      scheduleAmbientRestartOnQueue(after: 1.5, expectedGen: gen)
      return
    }
    speechRecognizer = activeRecognizer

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

    speechAudioEngine = engine
    speechRecognitionRequest = request

    DispatchQueue.main.async { [weak self] in
      self?.speechAudioChannel?.invokeMethod("onIosSpeechStatus", arguments: "listening")
    }

    speechRecognitionTask = activeRecognizer.recognitionTask(with: request) { [weak self] result, error in
      guard let self = self else { return }
      self.speechWorkQueue.async { [weak self] in
        guard let self = self, self.speechSessionGeneration == gen, self.ambientSpeechDesired, !self.modalVoiceSearchActive else { return }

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

    let rotateItem = DispatchWorkItem { [weak self] in
      guard let self = self, self.speechSessionGeneration == gen, self.ambientSpeechDesired, !self.modalVoiceSearchActive else { return }
      self.startOrRotateAmbientSessionOnQueue()
    }
    ambientRotationWorkItem = rotateItem
    speechWorkQueue.asyncAfter(deadline: .now() + 52.0, execute: rotateItem)
  }

  private func scheduleAmbientRestartOnQueue(after delaySec: TimeInterval, expectedGen: Int) {
    ambientRestartWorkItem?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self = self else { return }
      guard self.ambientSpeechDesired && !self.modalVoiceSearchActive && !self.isAppInBackground && !self.isInterruptedByExternalAudio else { return }
      guard self.speechSessionGeneration == expectedGen else { return }
      self.startOrRotateAmbientSessionOnQueue()
    }
    ambientRestartWorkItem = item
    speechWorkQueue.asyncAfter(deadline: .now() + delaySec, execute: item)
  }

  private func teardownSpeechEngineOnlyOnQueue() {
    if let engine = speechAudioEngine {
      if engine.isRunning {
        engine.stop()
      }
      engine.inputNode.removeTap(onBus: 0)
    }
    speechAudioEngine = nil

    speechRecognitionRequest?.endAudio()
    speechRecognitionRequest = nil

    speechRecognitionTask?.cancel()
    speechRecognitionTask = nil
  }

  private func teardownAmbientEngineOnQueue(keepVoiceSession: Bool) {
    ambientRotationWorkItem?.cancel()
    ambientRotationWorkItem = nil
    ambientRestartWorkItem?.cancel()
    ambientRestartWorkItem = nil

    if !modalVoiceSearchActive {
      teardownSpeechEngineOnlyOnQueue()
    }

    if !keepVoiceSession && !modalVoiceSearchActive {
      if !isInterruptedByExternalAudio {
        configureAudioSession(voiceActive: false, forceReactivate: true)
      }
      DispatchQueue.main.async { [weak self] in
        self?.speechAudioChannel?.invokeMethod("onIosSpeechStatus", arguments: "notListening")
      }
    }
  }

  private func stopIosAmbientEngineAsync(keepVoiceSession: Bool) {
    ambientSpeechDesired = false
    speechWorkQueue.async { [weak self] in
      guard let self = self else { return }
      if !self.modalVoiceSearchActive {
        self.speechSessionGeneration += 1
      }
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
      case "startIosModalVoiceSearch":
        var localeId: String? = nil
        if let args = call.arguments as? [String: Any] {
          localeId = args["localeId"] as? String
        }
        self.startIosModalVoiceSearchAsync(localeId: localeId)
        result(true)
      case "stopIosModalVoiceSearch":
        self.stopIosModalVoiceSearchAsync()
        result(true)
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
        self.configureAudioSession(voiceActive: self.isAnyVoiceActive, forceReactivate: true)
        result(true)
      case "unmuteBeep":
        if !self.isAnyVoiceActive {
          self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
        }
        result(true)
      case "ensureAudioSession":
        var userInitiatedPlay = false
        if let args = call.arguments as? [String: Any] {
          if let inBackground = args["inBackground"] as? Bool {
            self.isAppInBackground = inBackground
          }
          if let initiated = args["userInitiatedPlay"] as? Bool {
            userInitiatedPlay = initiated
          }
        }
        if userInitiatedPlay {
          self.isInterruptedByExternalAudio = false
        }
        let effectiveVoice = self.isAnyVoiceActive
        self.enforceAudioSessionWithRetries(
          voiceActive: effectiveVoice,
          notifyFlutter: !effectiveVoice || userInitiatedPlay
        )
        result(true)
      case "onAppBackgrounded":
        self.isAppInBackground = true
        self.stopIosModalVoiceSearchAsync()
        self.stopIosAmbientEngineAsync(keepVoiceSession: false)
        self.beginTemporaryBackgroundTask()
        self.enforceAudioSessionWithRetries(voiceActive: false, notifyFlutter: true)
        result(true)
      case "onAppForegrounded":
        self.isAppInBackground = false
        self.endTemporaryBackgroundTask()
        self.configureAudioSession(voiceActive: self.isAnyVoiceActive, forceReactivate: true)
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

    callObserver.setDelegate(self, queue: .main)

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

  /// Tracks cellular & VoIP CallKit calls so answered ("attended") phone calls reliably auto-resume
  /// playback as soon as the call is hung up ("cut"), even when iOS omits `.shouldResume` on InterruptionType.ended.
  func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
    ensureFlutterChannels()
    let anyActiveCall = callObserver.calls.contains(where: { !$0.hasEnded })

    if anyActiveCall {
      if !isPhoneCallActive {
        isPhoneCallActive = true
        wasInterruptedDuringPhoneCall = true
        isInterruptedByExternalAudio = true
        audioSessionRetryGeneration += 1
        beginTemporaryBackgroundTask()
        stopIosModalVoiceSearchAsync()
        stopIosAmbientEngineAsync(keepVoiceSession: false)
        speechAudioChannel?.invokeMethod(
          "onExternalAudioInterruptionBegan",
          arguments: ["isPhoneCall": true]
        )
      }
    } else {
      isPhoneCallActive = false
      if wasInterruptedDuringPhoneCall {
        wasInterruptedDuringPhoneCall = false
        isInterruptedByExternalAudio = false
        beginTemporaryBackgroundTask()

        // Allow ~0.45s (plus a 1.1s retry) for iOS Telephony / CallKit to release baseband audio hardware after hangup
        for delay in [0.45, 1.10] {
          DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            guard !self.isPhoneCallActive else { return }
            self.isInterruptedByExternalAudio = false
            self.configureAudioSession(voiceActive: self.isAnyVoiceActive, forceReactivate: true)
            self.speechAudioChannel?.invokeMethod(
              "onExternalAudioInterruptionEnded",
              arguments: ["shouldResume": true, "fromPhoneCall": true]
            )
            if delay > 1.0 {
              self.endTemporaryBackgroundTask()
            }
          }
        }
      }
    }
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
      self.configureAudioSession(voiceActive: self.isAnyVoiceActive, forceReactivate: true)
      if self.ambientSpeechDesired && !self.modalVoiceSearchActive && !self.isAppInBackground {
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
          self.configureAudioSession(voiceActive: self.isAnyVoiceActive, forceReactivate: true)
          if self.ambientSpeechDesired && !self.modalVoiceSearchActive && !self.isAppInBackground {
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
        let activeCallNow = self.isPhoneCallActive || self.callObserver.calls.contains(where: { !$0.hasEnded })
        if activeCallNow {
          self.wasInterruptedDuringPhoneCall = true
        }
        self.isInterruptedByExternalAudio = true
        self.audioSessionRetryGeneration += 1
        self.stopIosModalVoiceSearchAsync()
        self.stopIosAmbientEngineAsync(keepVoiceSession: false)
        self.speechAudioChannel?.invokeMethod(
          "onExternalAudioInterruptionBegan",
          arguments: ["isPhoneCall": activeCallNow]
        )

      case .ended:
        var shouldResume = false
        if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
          let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
          shouldResume = options.contains(.shouldResume)
        }
        let callStillActive = self.callObserver.calls.contains(where: { !$0.hasEnded })
        let resumeAfterCall = self.wasInterruptedDuringPhoneCall && !callStillActive
        let effectiveResume = shouldResume || resumeAfterCall

        if effectiveResume && !callStillActive {
          self.wasInterruptedDuringPhoneCall = false
          self.isPhoneCallActive = false
          self.isInterruptedByExternalAudio = false
          self.configureAudioSession(voiceActive: self.isAnyVoiceActive, forceReactivate: true)
        }
        self.speechAudioChannel?.invokeMethod(
          "onExternalAudioInterruptionEnded",
          arguments: ["shouldResume": effectiveResume, "fromPhoneCall": resumeAfterCall]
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
      if !self.isAnyVoiceActive {
        self.configureAudioSession(voiceActive: false)
      }
    }
  }

  @objc private func handleAppDidEnterBackground(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.isAppInBackground = true
      self.stopIosModalVoiceSearchAsync()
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

      // Safety catch: if the app was suspended during a long phone call and re-activated after hangup
      let anyActiveCall = self.callObserver.calls.contains(where: { !$0.hasEnded })
      if self.wasInterruptedDuringPhoneCall && !anyActiveCall {
        self.wasInterruptedDuringPhoneCall = false
        self.isPhoneCallActive = false
        self.isInterruptedByExternalAudio = false
        self.configureAudioSession(voiceActive: self.isAnyVoiceActive, forceReactivate: true)
        self.speechAudioChannel?.invokeMethod(
          "onExternalAudioInterruptionEnded",
          arguments: ["shouldResume": true, "fromPhoneCall": true]
        )
        return
      }

      guard !self.isInterruptedByExternalAudio else { return }
      self.configureAudioSession(voiceActive: self.isAnyVoiceActive, forceReactivate: true)
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AppDelegate.shared = self

    configureAudioSession(voiceActive: false, forceReactivate: true)
    UIApplication.shared.beginReceivingRemoteControlEvents()

    GeneratedPluginRegistrant.register(with: self)

    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)

    registerSystemObserversIfNeeded()
    ensureFlutterChannels()

    return result
  }
}
