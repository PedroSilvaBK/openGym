import Foundation
import HealthKit

// What kind of workout the watch runs for an openGym session (lib/watch-snapshot.js
// watchActivity): strength training, or the machine of an all-cardio routine. Workouts that are
// not gym sessions are Apple's Workout app's job; openGym imports them from Health.
enum WorkoutKind: String, CaseIterable {
    case strength, cycling, running, walking, elliptical, stairs, cardio

    init(name: String?) { self = WorkoutKind(rawValue: name ?? "") ?? .strength }

    var symbol: String {
        switch self {
        case .cycling: return "figure.indoor.cycle"
        case .running: return "figure.run"
        case .walking: return "figure.walk"
        case .elliptical: return "figure.elliptical"
        case .stairs: return "figure.stairs"
        case .cardio: return "heart.circle"
        case .strength: return "dumbbell.fill"
        }
    }

    var configuration: HKWorkoutConfiguration {
        let c = HKWorkoutConfiguration()
        c.locationType = .indoor
        switch self {
        case .strength: c.activityType = .traditionalStrengthTraining
        case .cycling: c.activityType = .cycling
        case .running: c.activityType = .running
        case .walking: c.activityType = .walking
        case .elliptical: c.activityType = .elliptical
        case .stairs: c.activityType = .stairClimbing
        case .cardio: c.activityType = .mixedCardio
        }
        return c
    }

    init(configuration c: HKWorkoutConfiguration) {
        switch c.activityType {
        case .cycling: self = .cycling
        case .running: self = .running
        case .walking: self = .walking
        case .elliptical: self = .elliptical
        case .stairClimbing: self = .stairs
        case .mixedCardio: self = .cardio
        default: self = .strength
        }
    }
}

// The watch's own HealthKit workout: it keeps the app running on the wrist with the screen down
// (so the rest countdown and its haptic still happen), reads heart rate and energy live,
// and saves ONE workout to Health when the session ends.
//
// One per session, whatever happens to the app: before starting, it asks HealthKit for a workout
// still running from before this process (watchOS relaunches an app that ended mid-workout, and
// handleActiveWorkoutRecovery lands here too) and carries on with that one instead of starting a
// second. `running` follows the session's own state, so a start that failed reads as not running
// and is tried again with the next snapshot.
@MainActor
final class WorkoutManager: NSObject, ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var heartRate: Double = 0
    @Published private(set) var energy: Double = 0
    @Published private(set) var kind: WorkoutKind = .strength

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var starting = false

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let quantities: [HKQuantityTypeIdentifier] = [.activeEnergyBurned, .heartRate]
        let share = Set<HKSampleType>([HKObjectType.workoutType()] + quantities.map { HKQuantityType($0) })
        let read = Set<HKObjectType>(quantities.map { HKQuantityType($0) })
        try? await store.requestAuthorization(toShare: share, read: read)
    }

    // A workout this app left running (ended mid-workout, relaunched by watchOS), or nil.
    private func recoverable() async -> HKWorkoutSession? {
        await withCheckedContinuation { cont in
            store.recoverActiveWorkoutSession { session, _ in cont.resume(returning: session) }
        }
    }

    // Only carries on with a workout left running; starts nothing new.
    func recover() async {
        guard session == nil, !starting else { return }
        starting = true
        defer { starting = false }
        if let found = await recoverable() { adopt(found) }
    }

    func start(_ kind: WorkoutKind = .strength, at date: Date = Date()) async {
        guard session == nil, !starting else { return }
        starting = true
        defer { starting = false }
        if let found = await recoverable() {
            adopt(found)
            return
        }
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: kind.configuration)
            adopt(session)
            session.startActivity(with: date)
            builder?.beginCollection(withStart: date) { _, error in
                if let error { NSLog("openGym watch: beginCollection: \(error)") }
            }
        } catch {
            NSLog("openGym watch: workout not started: \(error)")
        }
    }

    private func adopt(_ session: HKWorkoutSession) {
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: session.workoutConfiguration)
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        self.kind = WorkoutKind(configuration: session.workoutConfiguration)
        running = session.state == .running || session.state == .paused
    }

    // Saved to Health once the session reports .ended (the delegate below).
    func end() {
        guard let session else { return }
        if session.state == .notStarted || session.state == .prepared {
            reset()
            return
        }
        session.end()
    }

    private func finish(at date: Date) {
        guard let builder else { return reset() }
        builder.endCollection(withEnd: date) { [weak self] _, _ in
            builder.finishWorkout { _, error in
                if let error { NSLog("openGym watch: workout not saved: \(error)") }
                Task { @MainActor in self?.reset() }
            }
        }
    }

    private func reset() {
        session = nil
        builder = nil
        running = false
        heartRate = 0
        energy = 0
    }
}

extension WorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard workoutSession === self.session else { return }
            switch toState {
            case .running, .paused: self.running = true
            case .ended: self.finish(at: date)
            default: break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        NSLog("openGym watch: workout session failed: \(error)")
        Task { @MainActor in
            // Never got going: let the next snapshot try again rather than hold a dead session.
            if workoutSession === self.session, workoutSession.state != .running, workoutSession.state != .paused { self.reset() }
        }
    }
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let bpm = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?
            .mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        let kcal = workoutBuilder.statistics(for: HKQuantityType(.activeEnergyBurned))?
            .sumQuantity()?.doubleValue(for: .kilocalorie())
        Task { @MainActor in
            if let bpm { self.heartRate = bpm }
            if let kcal { self.energy = kcal }
        }
    }
}
