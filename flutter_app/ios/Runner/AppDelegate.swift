import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let restKey = "myroutine.rest.deadline"
  private let category = "WORKOUT_REST"
  private var routineChannel: FlutterMethodChannel?
  override func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    let skip = UNNotificationAction(identifier: "skip", title: "Skip / dismiss", options: [])
    let extend = UNNotificationAction(identifier: "extend", title: "+30 seconds", options: [])
    center.setNotificationCategories([UNNotificationCategory(identifier: category, actions: [skip, extend], intentIdentifiers: [], options: [])])
    return result
  }
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MyRoutinePlatform") else { return }
    let channel = FlutterMethodChannel(name: "com.example.myroutine/platform", binaryMessenger: registrar.messenger())
    routineChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "cancelRest": self.cancelRest(); result(nil)
      case "restState":
        result(UserDefaults.standard.object(forKey: self.restKey) == nil ? nil : ["deadline": UserDefaults.standard.double(forKey: self.restKey)])
      case "rest":
        let seconds = (call.arguments as? [String: Any])?["seconds"] as? Int ?? 90
        let deadline = Date().timeIntervalSince1970 * 1000 + Double(min(3600, max(1, seconds))) * 1000
        UserDefaults.standard.set(deadline, forKey: self.restKey)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { allowed, error in
          if allowed { self.scheduleRest(deadline) }
          DispatchQueue.main.async { result(nil) }
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
  private func cancelRest() {
    UserDefaults.standard.set(0.0, forKey: restKey)
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: ["restActive", "restDone"])
    center.removeDeliveredNotifications(withIdentifiers: ["restActive", "restDone"])
  }
  private func scheduleRest(_ deadline: Double) {
    UserDefaults.standard.set(deadline, forKey: restKey)
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: ["restActive", "restDone"])
    center.removeDeliveredNotifications(withIdentifiers: ["restActive", "restDone"])
    let active = UNMutableNotificationContent()
    active.title = "Rest between sets"
    active.body = "Use Skip or +30 seconds to control your rest."
    active.categoryIdentifier = category
    active.userInfo = ["deadline": deadline]
    center.add(UNNotificationRequest(identifier: "restActive", content: active, trigger: nil))
    let done = UNMutableNotificationContent()
    done.title = "Rest complete"
    done.body = "Ready for your next set?"
    done.sound = .default
    done.categoryIdentifier = category
    done.userInfo = ["deadline": deadline]
    let seconds = max(1, (deadline - Date().timeIntervalSince1970 * 1000) / 1000)
    center.add(UNNotificationRequest(identifier: "restDone", content: done, trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
  }
  override func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
    if response.notification.request.content.categoryIdentifier != category {
      super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
      return
    }
    let expected = (response.notification.request.content.userInfo["deadline"] as? NSNumber)?.doubleValue ?? 0
    let current = UserDefaults.standard.double(forKey: restKey)
    if current == expected && current > 0 {
      if response.actionIdentifier == "skip" { cancelRest() }
      if response.actionIdentifier == "extend" { scheduleRest(max(current, Date().timeIntervalSince1970 * 1000) + 30000) }
    }
    completionHandler()
  }
}