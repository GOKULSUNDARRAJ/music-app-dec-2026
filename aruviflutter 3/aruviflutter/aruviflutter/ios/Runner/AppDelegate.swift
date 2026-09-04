import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  var carplayChannel: FlutterMethodChannel?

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
    }
    
    return result
  }
}
