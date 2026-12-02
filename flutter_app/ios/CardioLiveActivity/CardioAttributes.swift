import ActivityKit
import Foundation

@available(iOS 16.2, *)
struct CardioAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var distanceMeters: Double
        var elapsedMillis: Int
        var updatedAt: Double
        var phase: String
    }
    var sessionKey: String
    var activity: String
}

@available(iOS 16.2, *)
struct WorkoutAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var startedAt: Date
        var elapsedSeconds: Int
        var completedSets: Int
        var totalSets: Int
        var paused: Bool
    }
}
