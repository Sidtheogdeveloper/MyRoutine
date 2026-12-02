import ActivityKit
import SwiftUI
import WidgetKit

@main
struct MyRoutineLiveWidgets: WidgetBundle {
    var body: some Widget {
        CardioLiveWidget()
        WorkoutLiveWidget()
    }
}

struct CardioLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CardioAttributes.self) { context in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "figure.run")
                    Text("MyRoutine · \(context.attributes.activity)").font(.headline)
                    Spacer()
                }
                HStack(alignment: .firstTextBaseline) {
                    metric("DISTANCE", String(format: "%.2f km", context.state.distanceMeters / 1000))
                    Spacer()
                    VStack(alignment: .leading) {
                        clock(context.state, stale: context.isStale).font(.title2.bold())
                        Text("TIME").font(.caption2)
                    }
                    Spacer()
                    metric(context.attributes.activity == "Cycling" ? "AVG SPEED" : "AVG PACE", pace(context))
                }
                Text(context.isStale ? "Open MyRoutine to refresh" : status(context.state.phase)).font(.caption)
            }
            .padding(16)
            .activityBackgroundTint(Color(red: 0.11, green: 0.13, blue: 0.11))
            .activitySystemActionForegroundColor(.white)
            .foregroundStyle(.white)
            .widgetURL(URL(string: "myroutine://cardio"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label(context.attributes.activity, systemImage: "figure.run").font(.headline) }
                DynamicIslandExpandedRegion(.trailing) { Text(String(format: "%.2f km", context.state.distanceMeters / 1000)).bold() }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        clock(context.state, stale: context.isStale)
                        Spacer()
                        Text(context.isStale ? "Open to refresh" : status(context.state.phase)).font(.caption)
                    }
                }
            } compactLeading: { Image(systemName: "figure.run") }
              compactTrailing: { Text(String(format: "%.1f", context.state.distanceMeters / 1000)).monospacedDigit() }
              minimal: { Image(systemName: "figure.run") }
            .widgetURL(URL(string: "myroutine://cardio"))
            .keylineTint(Color(red: 0.82, green: 1, blue: 0.35))
        }
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading) { Text(value).font(.title2.bold()); Text(title).font(.caption2) }
    }
    @ViewBuilder private func clock(_ state: CardioAttributes.ContentState, stale: Bool) -> some View {
        if state.phase == "recording" && !stale {
            Text(Date(timeIntervalSince1970: state.updatedAt / 1000 - Double(state.elapsedMillis) / 1000), style: .timer).monospacedDigit()
        } else {
            Text(String(format: "%02d:%02d", state.elapsedMillis / 60000, state.elapsedMillis / 1000 % 60)).monospacedDigit()
        }
    }
    private func status(_ phase: String) -> String {
        phase == "autoPaused" ? "Auto-paused · move to resume" : phase == "paused" ? "Paused" : "Recording"
    }
    private func pace(_ context: ActivityViewContext<CardioAttributes>) -> String {
        let s = context.state
        guard s.distanceMeters >= 20 && s.elapsedMillis > 0 else { return "—" }
        if context.attributes.activity == "Cycling" { return String(format: "%.1f km/h", s.distanceMeters * 3600 / Double(s.elapsedMillis)) }
        let seconds = Int(Double(s.elapsedMillis) / s.distanceMeters)
        return String(format: "%d:%02d /km", seconds / 60, seconds % 60)
    }
}

struct WorkoutLiveWidget: Widget {
    private let accent = Color(red: 0.82, green: 1, blue: 0.35)
    private let workoutURL = URL(string: "myroutine://workout")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutAttributes.self) { context in
            let state = context.state
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("MyRoutine", systemImage: "dumbbell.fill").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(state.paused ? "Paused" : "Workout in progress").font(.caption)
                }
                Text(state.title).font(.headline).lineLimit(1).privacySensitive()
                HStack(alignment: .firstTextBaseline) {
                    clock(state).font(.title2.bold())
                    Spacer()
                    Text("\(state.completedSets) of \(state.totalSets) sets").font(.subheadline)
                }
                if state.totalSets > 0 {
                    ProgressView(value: Double(state.completedSets), total: Double(state.totalSets))
                        .tint(accent)
                        .accessibilityLabel("Completed sets")
                }
            }
            .padding(16)
            .activityBackgroundTint(Color(red: 0.11, green: 0.13, blue: 0.11))
            .activitySystemActionForegroundColor(.white)
            .foregroundStyle(.white)
            .widgetURL(workoutURL)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Workout", systemImage: "dumbbell.fill").foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    clock(state).font(.headline)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(state.title).lineLimit(1).privacySensitive()
                        Spacer()
                        Text("\(state.completedSets) / \(state.totalSets) sets").font(.caption)
                    }
                }
            } compactLeading: {
                Image(systemName: "dumbbell.fill").foregroundStyle(accent)
            } compactTrailing: {
                Text("\(state.completedSets)/\(state.totalSets)").monospacedDigit()
                    .accessibilityLabel("\(state.completedSets) of \(state.totalSets) sets")
            } minimal: {
                Image(systemName: "dumbbell.fill").foregroundStyle(accent)
            }
            .widgetURL(workoutURL)
            .keylineTint(accent)
        }
    }

    @ViewBuilder private func clock(_ state: WorkoutAttributes.ContentState) -> some View {
        if state.paused {
            Text(String(format: "%d:%02d", state.elapsedSeconds / 60, state.elapsedSeconds % 60))
                .monospacedDigit()
        } else {
            Text(state.startedAt, style: .timer).monospacedDigit()
        }
    }
}
