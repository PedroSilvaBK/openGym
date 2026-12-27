import Capacitor
import Foundation
import HealthKit

/**
 * Reads the workouts other apps saved to Apple Health — Apple's own Workout app above all — for
 * lib/health-import.js to add to openGym's history (a run, a ride, a swim, yoga…).
 *
 *   authorize()               asks to read workouts (once; iOS never says whether it was allowed)
 *   workouts({ since })       [{ id, activity, indoor, swim, start, end, duration, distance,
 *                               energy, source }] that started at `since` (epoch ms) or later
 *
 * Workouts openGym's own apps saved (the watch's gym sessions) are left out: those sessions are in
 * openGym already. Read only: nothing is written or changed in Health from here.
 */
@objc(AppleHealthPlugin)
public class AppleHealthPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "AppleHealthPlugin"
    public let jsName = "AppleHealth"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "authorize", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "workouts", returnType: CAPPluginReturnPromise)
    ]

    private let store = HKHealthStore()

    private static let distanceTypes: [HKQuantityTypeIdentifier] = {
        var ids: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceWheelchair, .distanceDownhillSnowSports]
        if #available(iOS 18.0, *) { ids += [.distanceCrossCountrySkiing, .distanceRowing, .distancePaddleSports] }
        return ids
    }()

    @objc func authorize(_ call: CAPPluginCall) {
        guard HKHealthStore.isHealthDataAvailable() else { return call.resolve(["available": false]) }
        var read: Set<HKObjectType> = [HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned)]
        for id in Self.distanceTypes { read.insert(HKQuantityType(id)) }
        store.requestAuthorization(toShare: [], read: read) { ok, error in
            if let error { NSLog("openGym health: authorization: \(error)") }
            call.resolve(["available": true, "asked": ok])
        }
    }

    @objc func workouts(_ call: CAPPluginCall) {
        guard HKHealthStore.isHealthDataAvailable() else { return call.resolve(["workouts": []]) }
        let since = Date(timeIntervalSince1970: (call.getDouble("since") ?? 0) / 1000)
        let predicate = HKQuery.predicateForSamples(withStart: since, end: nil, options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        let own = Bundle.main.bundleIdentifier ?? "\u{0}"
        let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: 2000, sortDescriptors: [sort]) { _, samples, error in
            if let error { NSLog("openGym health: workouts: \(error)") }
            let list: [[String: Any]] = (samples as? [HKWorkout] ?? []).compactMap { w in
                // openGym's own (the iPhone app and its watch app share the bundle id prefix).
                if w.sourceRevision.source.bundleIdentifier.hasPrefix(own) { return nil }
                let metres = Self.distanceTypes
                    .compactMap { w.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }
                    .max() ?? 0
                let kcal = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
                let swim = (w.metadata?[HKMetadataKeySwimmingLocationType] as? NSNumber)?.intValue
                return [
                    "id": w.uuid.uuidString,
                    "activity": Self.key(w.workoutActivityType),
                    "indoor": (w.metadata?[HKMetadataKeyIndoorWorkout] as? Bool) ?? false,
                    "swim": swim == 1 ? "pool" : swim == 2 ? "open-water" : "",
                    "start": (w.startDate.timeIntervalSince1970 * 1000).rounded(),
                    "end": (w.endDate.timeIntervalSince1970 * 1000).rounded(),
                    "duration": w.duration,
                    "distance": metres,
                    "energy": kcal,
                    "source": w.sourceRevision.source.name,
                ]
            }
            call.resolve(["workouts": list])
        }
        store.execute(query)
    }

    // A stable name for the activity, for lib/health-import.js to title and to keep apart.
    static func key(_ t: HKWorkoutActivityType) -> String {
        switch t {
        case .running: return "running"
        case .walking: return "walking"
        case .cycling: return "cycling"
        case .handCycling: return "hand-cycling"
        case .swimming: return "swimming"
        case .hiking: return "hiking"
        case .elliptical: return "elliptical"
        case .rowing: return "rowing"
        case .stairClimbing, .stairs: return "stair-stepper"
        case .stepTraining: return "step-training"
        case .highIntensityIntervalTraining: return "hiit"
        case .yoga: return "yoga"
        case .pilates: return "pilates"
        case .taiChi: return "tai-chi"
        case .mindAndBody: return "mind-and-body"
        case .barre: return "barre"
        case .flexibility: return "flexibility"
        case .cooldown: return "cooldown"
        case .preparationAndRecovery: return "recovery"
        case .coreTraining: return "core-training"
        case .functionalStrengthTraining: return "functional-strength"
        case .traditionalStrengthTraining: return "strength-training"
        case .crossTraining: return "cross-training"
        case .mixedCardio: return "mixed-cardio"
        case .jumpRope: return "jump-rope"
        case .kickboxing: return "kickboxing"
        case .boxing: return "boxing"
        case .martialArts: return "martial-arts"
        case .wrestling: return "wrestling"
        case .cardioDance: return "dance"
        case .socialDance: return "social-dance"
        case .wheelchairWalkPace: return "wheelchair-walk"
        case .wheelchairRunPace: return "wheelchair-run"
        case .climbing: return "climbing"
        case .crossCountrySkiing: return "cross-country-skiing"
        case .downhillSkiing: return "downhill-skiing"
        case .snowboarding: return "snowboarding"
        case .snowSports: return "snow-sports"
        case .skatingSports: return "skating"
        case .paddleSports: return "paddling"
        case .surfingSports: return "surfing"
        case .sailing: return "sailing"
        case .waterFitness: return "water-fitness"
        case .waterSports: return "water-sports"
        case .waterPolo: return "water-polo"
        case .soccer: return "soccer"
        case .basketball: return "basketball"
        case .tennis: return "tennis"
        case .tableTennis: return "table-tennis"
        case .badminton: return "badminton"
        case .squash: return "squash"
        case .racquetball: return "racquetball"
        case .pickleball: return "pickleball"
        case .volleyball: return "volleyball"
        case .handball: return "handball"
        case .hockey: return "hockey"
        case .americanFootball: return "american-football"
        case .australianFootball: return "australian-football"
        case .rugby: return "rugby"
        case .baseball: return "baseball"
        case .softball: return "softball"
        case .cricket: return "cricket"
        case .lacrosse: return "lacrosse"
        case .golf: return "golf"
        case .discSports: return "disc-sports"
        case .bowling: return "bowling"
        case .archery: return "archery"
        case .fencing: return "fencing"
        case .gymnastics: return "gymnastics"
        case .trackAndField: return "track-and-field"
        case .equestrianSports: return "equestrian"
        case .fishing: return "fishing"
        case .hunting: return "hunting"
        case .play: return "play"
        case .fitnessGaming: return "fitness-gaming"
        case .swimBikeRun: return "multisport"
        case .underwaterDiving: return "diving"
        case .curling: return "curling"
        default: return "other"
        }
    }
}
