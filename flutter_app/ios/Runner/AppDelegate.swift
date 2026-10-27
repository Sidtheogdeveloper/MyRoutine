import Flutter
import UIKit
import UserNotifications
import AVFoundation

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, AVSpeechSynthesizerDelegate {
  private let speaker = AVSpeechSynthesizer()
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
      case "openMapCopyright":
        UIApplication.shared.open(URL(string: "https://www.openstreetmap.org/copyright")!) { opened in
          if opened { result(nil) }
          else { result(FlutterError(code: "browser_unavailable", message: "No browser could open the attribution page", details: nil)) }
        }
      case "speak":
        do {
          try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
          try AVAudioSession.sharedInstance().setActive(true)
          self.speaker.delegate = self
          self.speaker.stopSpeaking(at: .immediate)
          let text = (call.arguments as? [String: Any])?["text"] as? String ?? ""
          self.speaker.speak(AVSpeechUtterance(string: text)); result(true)
        } catch { result(FlutterError(code: "speech_unavailable", message: error.localizedDescription, details: nil)) }
      case "stopSpeech":
        self.speaker.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        result(nil)
      case "cardioNotifications":
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { allowed, _ in
          DispatchQueue.main.async { result(allowed) }
        }
      case "reminders":
        let json = (call.arguments as? [String: Any])?["json"] as? String ?? "[]"
        guard let bytes = json.data(using: .utf8), let rows = (try? JSONSerialization.jsonObject(with: bytes)) as? [[String: Any]] else {
          result(FlutterError(code: "invalid_reminders", message: "Invalid reminder settings", details: nil)); return
        }
        self.scheduleReminders(rows, result: result)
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
  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
  private func scheduleReminders(_ rows: [[String: Any]], result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: (1...7).map { "training_\($0)" })
    let group = DispatchGroup()
    var scheduleError: Error?
    for row in rows where row["enabled"] as? Bool == true {
      guard let day = row["day"] as? Int, let hour = row["hour"] as? Int, let minute = row["minute"] as? Int,
            (1...7).contains(day), (0...23).contains(hour), (0...59).contains(minute) else { continue }
      var date = DateComponents(); date.weekday = day % 7 + 1; date.hour = hour; date.minute = minute
      let content = UNMutableNotificationContent(); content.title = "Time for your workout"
      content.body = "Your next session starts with showing up. Open MyRoutine to train."; content.sound = .default
      group.enter()
      center.add(UNNotificationRequest(identifier: "training_\(day)", content: content,
        trigger: UNCalendarNotificationTrigger(dateMatching: date, repeats: true))) { error in
          DispatchQueue.main.async { if let error = error { scheduleError = error }; group.leave() }
        }
    }
    group.notify(queue: .main) {
      if let error = scheduleError { result(FlutterError(code: "reminder_error", message: error.localizedDescription, details: nil)) }
      else { result(nil) }
    }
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
