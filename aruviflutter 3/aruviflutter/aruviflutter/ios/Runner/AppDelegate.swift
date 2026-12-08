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

  /// Shared headless-capable FlutterEngine so launching Aruvi directly from a CarPlay display
  /// (when no iPhone UIWindowScene / FlutterViewController exists yet) boots Dart & all plugins
  /// cleanly without crashing in `FlutterAppDelegate.registrar(forPlugin:)`.
  lazy var sharedFlutterEngine = FlutterEngine(
    name: "com.aruvi.sharedFlutterEngine",
    project: nil,
    allowHeadlessExecution: true
  )
  private var isSharedEngineRunning: Bool = false
  weak var primaryFlutterViewController: FlutterViewController?

  var carplayChannel: FlutterMethodChannel?
  var speechAudioChannel: FlutterMethodChannel?
  var volumeChannel: FlutterMethodChannel?
  var deepLinkChannel: FlutterMethodChannel?
  var pendingInitialDeepLink: String? = nil

  private weak var boundMessenger: FlutterBinaryMessenger?

  func ensureSharedFlutterEngineRunning() {
    if !isSharedEngineRunning {
      isSharedEngineRunning = true
      _ = sharedFlutterEngine.run()
      GeneratedPluginRegistrant.register(with: sharedFlutterEngine)
    }
  }

  func dispatchIncomingDeepLink(_ url: URL) {
    let urlString = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !urlString.isEmpty else { return }
    pendingInitialDeepLink = urlString
    ensureFlutterChannels()
    deepLinkChannel?.invokeMethod("onDeepLink", arguments: urlString)
  }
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
  private var keepVoiceSessionActive: Bool = false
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

  // Native iOS System Volume Control (`com.saalai.salaimusicapp/volume`) via MPVolumeView
  private var systemVolumeView: MPVolumeView?
  private var volumeChangeGeneration: Int = 0
  private var lastRequestedSystemVolume: Float? = nil
  private var lastRequestedVolumeUptime: TimeInterval = 0

  private var isAnyVoiceActive: Bool {
    return (ambientSpeechDesired || keepVoiceSessionActive || modalVoiceSearchActive) && !isAppInBackground && !isCarPlayConnected()
  }

  private func findActiveHostWindow() -> UIWindow? {
    if let vcWin = findSceneFlutterViewController()?.view.window {
      return vcWin
    }
    if let w = window {
      return w
    }
    for scene in UIApplication.shared.connectedScenes {
      if let windowScene = scene as? UIWindowScene {
        if let keyWin = windowScene.windows.first(where: { $0.isKeyWindow }) {
          return keyWin
        }
        if let firstWin = windowScene.windows.first {
          return firstWin
        }
      }
    }
    return nil
  }

  private func findVolumeSlider(in view: UIView) -> UISlider? {
    for sub in view.subviews {
      if let slider = sub as? UISlider {
        return slider
      }
      if let nested = findVolumeSlider(in: sub) {
        return nested
      }
    }
    return nil
  }

  private func currentEffectiveSystemVolume() -> Float {
    let now = ProcessInfo.processInfo.systemUptime
    if let recent = lastRequestedSystemVolume, (now - lastRequestedVolumeUptime) < 1.5 {
      return recent
    }
    return AVAudioSession.sharedInstance().outputVolume
  }

  /// Programmatically adjusts iPhone hardware system volume (`0.0 ... 1.0`) via `MPVolumeView`
  /// attached inside the active `UIWindow` viewport, then detaches cleanly after `0.85s` so
  /// physical side volume buttons continue displaying Apple's native volume HUD.
  private func setIosSystemVolume(_ rawVolume: Float) {
    let clamped = max(0.0, min(1.0, rawVolume))
    lastRequestedSystemVolume = clamped
    lastRequestedVolumeUptime = ProcessInfo.processInfo.systemUptime

    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.volumeChangeGeneration += 1
      let gen = self.volumeChangeGeneration

      let vv: MPVolumeView
      if let existing = self.systemVolumeView {
        vv = existing
      } else {
        let created = MPVolumeView(frame: CGRect(x: 2, y: 2, width: 24, height: 24))
        created.alpha = 0.015
        created.isUserInteractionEnabled = false
        created.clipsToBounds = true
        self.systemVolumeView = created
        vv = created
      }

      vv.isHidden = false
      if let hostWindow = self.findActiveHostWindow() {
        if vv.superview !== hostWindow {
          vv.removeFromSuperview()
          hostWindow.addSubview(vv)
        }
      } else if let vcView = self.findSceneFlutterViewController()?.view {
        if vv.superview !== vcView {
          vv.removeFromSuperview()
          vcView.addSubview(vv)
        }
      }
      vv.setNeedsLayout()
      vv.layoutIfNeeded()

      let applySlider: () -> Void = { [weak self] in
        guard let self = self, self.volumeChangeGeneration == gen, let activeVV = self.systemVolumeView else { return }
        activeVV.setNeedsLayout()
        activeVV.layoutIfNeeded()
        if let slider = self.findVolumeSlider(in: activeVV) {
          slider.setValue(clamped, animated: false)
          slider.value = clamped
          slider.sendActions(for: [.valueChanged, .touchUpInside])
        }
      }

      // Apply across 3 main-runloop ticks (+15ms, +85ms, +210ms) so MPVolumeController route binding always commits
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.015, execute: applySlider)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.085, execute: applySlider)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.210, execute: applySlider)

      DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in
        guard let self = self, self.volumeChangeGeneration == gen else { return }
        self.systemVolumeView?.removeFromSuperview()
      }
    }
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
    var didChangeCategory = false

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
        didChangeCategory = true
      }
      if !alreadyConfigured || forceReactivate {
        try? session.setActive(true)
      }
      if !isEarPodOrHeadsetConnected() {
        let routedToReceiver = session.currentRoute.outputs.contains(where: { $0.portType == .builtInReceiver })
        if !alreadyConfigured || forceReactivate || routedToReceiver {
          try? session.overrideOutputAudioPort(.speaker)
        }
      }
    } else {
      let alreadyPlayback =
        session.category == .playback &&
        session.mode == .default &&
        session.categoryOptions.isEmpty

      if !alreadyPlayback || forceReactivate {
        if !alreadyPlayback {
          didChangeCategory = true
        }
        try? session.overrideOutputAudioPort(.none)
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
      }
      DispatchQueue.main.async {
        UIApplication.shared.beginReceivingRemoteControlEvents()
      }
    }

    // If AVAudioSession switched categories within 3s of a voice volume command, re-sync the new category's hardware volume
    if didChangeCategory,
       let recentVol = lastRequestedSystemVolume,
       (ProcessInfo.processInfo.systemUptime - lastRequestedVolumeUptime) < 3.0 {
      setIosSystemVolume(recentVol)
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
    keepVoiceSessionActive = true
    if let loc = localeId, !loc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      speechLocaleId = loc
    }

    // If modal VoiceSearchSheet is currently open, wait until modal search finishes
    if modalVoiceSearchActive { return }

    requestSpeechAndMicPermissionsIfNeeded { [weak self] granted in
      guard let self = self else { return }
      if !granted {
        self.ambientSpeechDesired = false
        self.keepVoiceSessionActive = false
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
      if !isEarPodOrHeadsetConnected() {
        let session = AVAudioSession.sharedInstance()
        if session.currentRoute.outputs.contains(where: { $0.portType == .builtInReceiver }) {
          try? session.overrideOutputAudioPort(.speaker)
        }
      }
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
      keepVoiceSessionActive = false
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
    keepVoiceSessionActive = keepVoiceSession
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
    if let primary = primaryFlutterViewController {
      return primary
    }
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
    ensureSharedFlutterEngineRunning()
    let resolvedMessenger: FlutterBinaryMessenger = sharedFlutterEngine.binaryMessenger

    if boundMessenger === resolvedMessenger
      && speechAudioChannel != nil
      && carplayChannel != nil
      && volumeChannel != nil
      && deepLinkChannel != nil {
      return resolvedMessenger
    }
    boundMessenger = resolvedMessenger

    let cpChannel = FlutterMethodChannel(
      name: "com.saalai.salaimusicapp/carplay",
      binaryMessenger: resolvedMessenger
    )
    carplayChannel = cpChannel

    let dlChannel = FlutterMethodChannel(
      name: "com.saalai.salaimusicapp/deeplink",
      binaryMessenger: resolvedMessenger
    )
    deepLinkChannel = dlChannel
    dlChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      if call.method == "getInitialLink" {
        let initial = self.pendingInitialDeepLink
        self.pendingInitialDeepLink = nil
        result(initial)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let volChannel = FlutterMethodChannel(
      name: "com.saalai.salaimusicapp/volume",
      binaryMessenger: resolvedMessenger
    )
    volumeChannel = volChannel

    volChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      switch call.method {
      case "volumeUp":
        let current = self.currentEffectiveSystemVolume()
        let target = min(1.0, current + 0.15)
        self.setIosSystemVolume(target)
        result(Int(round(target * 10.0)))
      case "volumeDown":
        let current = self.currentEffectiveSystemVolume()
        let target = max(0.0, current - 0.15)
        self.setIosSystemVolume(target)
        result(Int(round(target * 10.0)))
      case "setVolumeLevel":
        var level = 5
        if let args = call.arguments as? [String: Any] {
          if let intVal = args["level"] as? Int {
            level = intVal
          } else if let numVal = args["level"] as? NSNumber {
            level = numVal.intValue
          }
        }
        let clampedLevel = max(0, min(10, level))
        let target = Float(clampedLevel) / 10.0
        self.setIosSystemVolume(target)
        result(clampedLevel)
      case "getVolumeLevel":
        let scale10 = Int(round(self.currentEffectiveSystemVolume() * 10.0))
        result(max(0, min(10, scale10)))
      default:
        result(FlutterMethodNotImplemented)
      }
    }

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
        var explicitVoiceActive: Bool? = nil
        if let args = call.arguments as? [String: Any] {
          if let inBackground = args["inBackground"] as? Bool {
            self.isAppInBackground = inBackground
          }
          if let initiated = args["userInitiatedPlay"] as? Bool {
            userInitiatedPlay = initiated
          }
          if let va = args["voiceActive"] as? Bool {
            explicitVoiceActive = va
          }
        }
        if userInitiatedPlay {
          self.isInterruptedByExternalAudio = false
        }
        let effectiveVoice = (explicitVoiceActive ?? self.isAnyVoiceActive) && !self.isAppInBackground && !self.isCarPlayConnected()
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

    // Boot the shared headless-capable FlutterEngine and register all plugins against it
    // (never `register(with: self)` on FlutterAppDelegate, which crashes when cold-launched directly from CarPlay!)
    ensureSharedFlutterEngineRunning()

    if let launchUrl = launchOptions?[.url] as? URL {
      pendingInitialDeepLink = launchUrl.absoluteString
    }

    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)

    registerSystemObserversIfNeeded()
    ensureFlutterChannels()

    return result
  }

  override func application(
    _ application: UIApplication,
    configurationForConnecting connectingSceneSession: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    if connectingSceneSession.role.rawValue == "CPTemplateApplicationSceneSessionRoleApplication" {
      let config = UISceneConfiguration(name: "CarPlay", sessionRole: connectingSceneSession.role)
      config.delegateClass = CarPlaySceneDelegate.self
      return config
    }
    let config = UISceneConfiguration(name: "flutter", sessionRole: connectingSceneSession.role)
    config.delegateClass = PhoneSceneDelegate.self
    config.storyboard = nil
    return config
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    dispatchIncomingDeepLink(url)
    return super.application(app, open: url, options: options)
  }

  override func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
  ) -> Bool {
    if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
       let webUrl = userActivity.webpageURL {
      dispatchIncomingDeepLink(webUrl)
    }
    return super.application(application, continue: userActivity, restorationHandler: restorationHandler)
  }
}

/// Custom UIWindowSceneDelegate for the iPhone screen that attaches a programmatic UIWindow
/// to `AppDelegate.sharedFlutterEngine` instead of creating a conflicting second engine from `Main.storyboard`.
@objc(PhoneSceneDelegate)
final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene else { return }
    guard let appDelegate = (UIApplication.shared.delegate as? AppDelegate) ?? AppDelegate.shared else { return }

    appDelegate.ensureSharedFlutterEngineRunning()

    if let existingVC = appDelegate.sharedFlutterEngine.viewController {
      existingVC.view.removeFromSuperview()
      appDelegate.sharedFlutterEngine.viewController = nil
    }

    let flutterVC = FlutterViewController(
      engine: appDelegate.sharedFlutterEngine,
      nibName: nil,
      bundle: nil
    )
    appDelegate.primaryFlutterViewController = flutterVC

    let win = UIWindow(windowScene: windowScene)
    win.backgroundColor = .black
    win.rootViewController = flutterVC
    self.window = win
    appDelegate.window = win
    win.makeKeyAndVisible()

    appDelegate.ensureFlutterChannels()

    for urlContext in connectionOptions.urlContexts {
      _ = appDelegate.application(
        UIApplication.shared,
        open: urlContext.url,
        options: [:]
      )
    }
    for userActivity in connectionOptions.userActivities {
      _ = appDelegate.application(
        UIApplication.shared,
        continue: userActivity,
        restorationHandler: { _ in }
      )
    }
  }

  func sceneDidBecomeActive(_ scene: UIScene) {
    if let appDelegate = (UIApplication.shared.delegate as? AppDelegate) ?? AppDelegate.shared {
      if let win = self.window {
        appDelegate.window = win
      }
      appDelegate.ensureFlutterChannels()
    }
    window?.rootViewController?.view.setNeedsLayout()
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    guard let appDelegate = (UIApplication.shared.delegate as? AppDelegate) ?? AppDelegate.shared else { return }
    for ctx in URLContexts {
      _ = appDelegate.application(
        UIApplication.shared,
        open: ctx.url,
        options: [:]
      )
    }
  }

  func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    guard let appDelegate = (UIApplication.shared.delegate as? AppDelegate) ?? AppDelegate.shared else { return }
    _ = appDelegate.application(
      UIApplication.shared,
      continue: userActivity,
      restorationHandler: { _ in }
    )
  }

  func sceneDidDisconnect(_ scene: UIScene) {
    if let appDelegate = (UIApplication.shared.delegate as? AppDelegate) ?? AppDelegate.shared {
      if window?.rootViewController === appDelegate.primaryFlutterViewController {
        window?.rootViewController = nil
        appDelegate.sharedFlutterEngine.viewController = nil
        appDelegate.primaryFlutterViewController = nil
      }
      if appDelegate.window === window {
        appDelegate.window = nil
      }
    }
    window = nil
  }
}
