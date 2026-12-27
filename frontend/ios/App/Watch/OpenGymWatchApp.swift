import HealthKit
import SwiftUI
import WatchKit

@main
struct OpenGymWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @StateObject private var model = WatchModel.shared

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model)
        }
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        Task { @MainActor in
            WatchModel.shared.activate()
            #if DEBUG
            await WatchModel.shared.runDebugScript()
            #endif
        }
    }

    // A session started on the phone (WatchPlugin.startWatchApp): HealthKit opens this app with the
    // workout configuration, and the workout starts here without a tap.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in await WatchModel.shared.workout.start(WorkoutKind(configuration: workoutConfiguration)) }
    }

    // watchOS relaunched the app with its workout still running (it ended mid-workout): carry on
    // with that one, so the session stays one workout in Health.
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in await WatchModel.shared.workout.recover() }
    }
}
