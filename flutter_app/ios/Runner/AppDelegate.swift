import Flutter
import UIKit
import UserNotifications
import AVFoundation
import ActivityKit
import Speech
import CoreMotion
import firebase_messaging

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, AVSpeechSynthesizerDelegate {
  private let setDictation = SetDictation()
  private let speaker = AVSpeechSynthesizer()
  private let restKey = "myroutine.rest.deadline"
  private let category = "WORKOUT_REST"
  private let pedometer = CMPedometer()
  private var stepStart: Date?
  private var stepCount: Int?
  private var stepFailure = false
  override func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()
    let skip = UNNotificationAction(identifier: "skip", title: "Skip / dismiss", options: [])
    let extend = UNNotificationAction(identifier: "extend", title: "+30 seconds", options: [])
    center.setNotificationCategories([UNNotificationCategory(identifier: category, actions: [skip, extend], intentIdentifiers: [], options: [])])
    return result
  }
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MyRoutinePlatform") else { return }
    let channel = FlutterMethodChannel(name: "com.example.myroutine/platform", binaryMessenger: registrar.messenger())
    FlutterEventChannel(name: "com.example.myroutine/cardio_actions", binaryMessenger: registrar.messenger()).setStreamHandler(CardioLiveEvents.shared)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "transcribeSet": self.setDictation.start(result)
      case "cancelTranscription": self.setDictation.finish(nil); result(nil)
      case "startCardioSteps": result(self.startCardioSteps())
      case "readCardioSteps": result(self.stepFailure ? -1 : self.stepCount)
      case "stopCardioSteps": self.stopCardioSteps(result)
      case "cardioLive":
        let payload = call.arguments as? [String: Any] ?? [:]
        if #available(iOS 16.2, *) {
          Task { @MainActor in
            do { result(try await CardioActivitySupport.publish(payload)) }
            catch { result(false) }
          }
        } else { result(false) }
      case "clearCardioLive":
        if #available(iOS 16.2, *) {
          Task { @MainActor in await CardioActivitySupport.clear(); result(nil) }
        } else { result(nil) }
      case "workoutLive":
        let payload = call.arguments as? [String: Any] ?? [:]
        if #available(iOS 16.2, *) {
          DispatchQueue.main.async {
            WorkoutActivitySupport.enqueue {
              result((try? await WorkoutActivitySupport.publish(payload)) ?? false)
            }
          }
        } else { result(false) }
      case "clearWorkoutLive":
        if #available(iOS 16.2, *) {
          DispatchQueue.main.async {
            WorkoutActivitySupport.enqueue {
              await WorkoutActivitySupport.clear()
              result(nil)
            }
          }
        } else { result(nil) }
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

  private func startCardioSteps() -> Bool {
    let status = CMPedometer.authorizationStatus()
    guard CMPedometer.isStepCountingAvailable(), status != .denied, status != .restricted else { return false }
    pedometer.stopUpdates()
    let start = Date()
    stepStart = start
    stepCount = nil
    stepFailure = false
    pedometer.startUpdates(from: start) { [weak self] data, error in
      DispatchQueue.main.async {
        guard let self = self, self.stepStart == start else { return }
        if let count = data?.numberOfSteps.intValue {
          self.stepCount = count
        } else if error != nil {
          self.stepFailure = true
        }
      }
    }
    return true
  }

  private func stopCardioSteps(_ result: @escaping FlutterResult) {
    guard let start = stepStart else { result(nil); return }
    let latest = stepCount
    stepStart = nil
    stepCount = nil
    stepFailure = false
    pedometer.stopUpdates()
    guard CMPedometer.authorizationStatus() == .authorized else { result(latest); return }
    pedometer.queryPedometerData(from: start, to: Date()) { data, _ in
      DispatchQueue.main.async {
        result(data.map { max($0.numberOfSteps.intValue, latest ?? 0) } ?? latest)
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

final class CardioLiveEvents: NSObject, FlutterStreamHandler {
  static let shared = CardioLiveEvents()
  private var sink: FlutterEventSink?
  private var pending: [[String: Any]] = []
  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    let queued = pending; pending.removeAll()
    for event in queued { events(event) }
    return nil
  }
  func onCancel(withArguments arguments: Any?) -> FlutterError? { sink = nil; return nil }
  func open(_ url: URL) {
    guard url.scheme == "myroutine", url.host == "cardio" else { return }
    let event: [String: Any] = ["action": "open", "sessionKey": "", "phase": ""]
    if let sink = sink { sink(event) } else if pending.count < 8 { pending.append(event) }
  }
}

@available(iOS 16.2, *)
enum CardioActivitySupport {
  @MainActor static func publish(_ payload: [String: Any]) async throws -> Bool {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
    let key = payload["sessionKey"] as? String ?? ""
    let state = CardioAttributes.ContentState(
      distanceMeters: (payload["distanceMeters"] as? NSNumber)?.doubleValue ?? 0,
      elapsedMillis: (payload["elapsedMillis"] as? NSNumber)?.intValue ?? 0,
      updatedAt: (payload["updatedAt"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970 * 1000,
      phase: payload["phase"] as? String ?? "paused")
    let content = ActivityContent(state: state, staleDate: state.phase == "paused" ? nil : Date().addingTimeInterval(60))
    if let existing = Activity<CardioAttributes>.activities.first(where: { $0.attributes.sessionKey == key }) {
      await existing.update(content); return true
    }
    guard payload["start"] as? Bool == true else { return false }
    await clear()
    _ = try Activity<CardioAttributes>.request(
      attributes: CardioAttributes(sessionKey: key, activity: payload["activity"] as? String ?? "Cardio"),
      content: content, pushType: nil)
    return true
  }
  @MainActor static func clear() async {
    for activity in Activity<CardioAttributes>.activities {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }
}

@available(iOS 16.2, *)
@MainActor
private enum WorkoutActivitySupport {
  private static var pending: Task<Void, Never>?

  static func enqueue(_ operation: @escaping @MainActor () async -> Void) {
    let previous = pending
    pending = Task {
      await previous?.value
      await operation()
    }
  }

  static func publish(_ payload: [String: Any]) async throws -> Bool {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
    guard let elapsed = (payload["elapsedSeconds"] as? NSNumber)?.intValue,
          let baseMillis = (payload["startedAtMillis"] as? NSNumber)?.doubleValue,
          baseMillis.isFinite,
          let completed = (payload["completedSets"] as? NSNumber)?.intValue,
          let total = (payload["totalSets"] as? NSNumber)?.intValue else { return false }
    let now = Date()
    let elapsedSeconds = max(0, elapsed)
    let title = (payload["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let state = WorkoutAttributes.ContentState(
      title: title.isEmpty ? "Workout" : String(title.prefix(100)),
      startedAt: baseMillis > 0
        ? min(now, Date(timeIntervalSince1970: baseMillis / 1000))
        : now.addingTimeInterval(-Double(elapsedSeconds)),
      elapsedSeconds: elapsedSeconds,
      completedSets: min(max(0, completed), max(0, total)),
      totalSets: max(0, total),
      paused: payload["paused"] as? Bool ?? false)
    let content = ActivityContent(state: state, staleDate: nil)
    let activities = Activity<WorkoutAttributes>.activities
    if let existing = activities.first {
      await existing.update(content)
      for duplicate in activities.dropFirst() {
        await duplicate.end(nil, dismissalPolicy: .immediate)
      }
      return true
    }
    _ = try Activity<WorkoutAttributes>.request(attributes: WorkoutAttributes(), content: content, pushType: nil)
    return true
  }

  static func clear() async {
    for activity in Activity<WorkoutAttributes>.activities {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }
}

private final class SetDictation {
  private let engine = AVAudioEngine()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var reply: FlutterResult?
  private var timeout: DispatchWorkItem?
  private var hasTap = false
  private var latest: String?
  private var runID = UUID()

  func start(_ result: @escaping FlutterResult) {
    guard reply == nil,
          let recognizer = SFSpeechRecognizer(),
          recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
      result(unavailable); return
    }
    reply = result
    latest = nil
    runID = UUID()
    let id = runID
    SFSpeechRecognizer.requestAuthorization { [weak self] status in
      DispatchQueue.main.async {
        guard let self, self.reply != nil, self.runID == id else { return }
        guard status == .authorized else { self.finish(self.unavailable); return }
        AVAudioSession.sharedInstance().requestRecordPermission { allowed in
          DispatchQueue.main.async {
            guard self.reply != nil, self.runID == id else { return }
            if allowed { self.listen(recognizer, id: id) }
            else { self.finish(self.unavailable) }
          }
        }
      }
    }
  }

  private var unavailable: FlutterError {
    FlutterError(code: "speech_unavailable", message: "On-device speech is unavailable.", details: nil)
  }

  private func listen(_ recognizer: SFSpeechRecognizer, id: UUID) {
    let audio = AVAudioSession.sharedInstance()
    do {
      try audio.setCategory(.record, mode: .measurement)
      try audio.setActive(true)
      let buffer = SFSpeechAudioBufferRecognitionRequest()
      buffer.requiresOnDeviceRecognition = true
      buffer.shouldReportPartialResults = true
      request = buffer
      let input = engine.inputNode
      let format = input.outputFormat(forBus: 0)
      guard format.sampleRate > 0 && format.channelCount > 0 else { finish(unavailable); return }
      input.installTap(onBus: 0, bufferSize: 1024, format: format) { data, _ in buffer.append(data) }
      hasTap = true
      engine.prepare()
      try engine.start()
      task = recognizer.recognitionTask(with: buffer) { [weak self] response, error in
        DispatchQueue.main.async {
          guard let self, self.reply != nil, self.runID == id else { return }
          if let response { self.latest = response.bestTranscription.formattedString }
          if response?.isFinal == true || error != nil {
            if let text = self.latest, !text.isEmpty { self.finish(text) }
            else { self.finish(self.unavailable) }
          }
        }
      }
      let stop = DispatchWorkItem { [weak self] in
        guard let self, self.runID == id else { return }
        if let text = self.latest, !text.isEmpty { self.finish(text) }
        else { self.finish(self.unavailable) }
      }
      timeout = stop
      DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: stop)
    } catch { finish(unavailable) }
  }

  func finish(_ value: Any?) {
    guard let callback = reply else { return }
    reply = nil
    timeout?.cancel()
    timeout = nil
    engine.stop()
    if hasTap { engine.inputNode.removeTap(onBus: 0); hasTap = false }
    request?.endAudio()
    task?.cancel()
    request = nil
    task = nil
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    callback(value)
  }
}
