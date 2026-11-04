import Flutter
import UIKit
import AVFoundation

@main
@objc class AppDelegate: FlutterAppDelegate {
  var carplayChannel: FlutterMethodChannel?
  var speechAudioChannel: FlutterMethodChannel?

  private func isEarPodOrHeadsetConnected() -> Bool {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    for port in outputs {
      switch port.portType {
      case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .headsetMic, .usbAudio, .airPlay:
        return true
      default:
        continue
      }
    }
    return false
  }

  @objc private func handleAudioRouteChange(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.speechAudioChannel?.invokeMethod("onEarPodStateChanged", arguments: self.isEarPodOrHeadsetConnected())
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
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
        case "muteBeep", "unmuteBeep":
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
    }
    
    return result
  }
}
