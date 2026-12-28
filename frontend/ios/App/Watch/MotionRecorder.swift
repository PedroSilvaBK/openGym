import CoreMotion
import Foundation
import WatchKit

/*
 * Training data for set detection (ml/README.md): the watch's motion at 100 Hz while a workout
 * session runs, and when each set began and ended. Off until Record motion is switched on here
 * (HomeView). Two files per recording, sent to the phone when it ends (SessionStore.sendRecordings):
 *
 *   <name>.motion  the samples (Recording.columns)
 *   <name>.json    the manifest: start, end, device, workout, labels, heart rate
 *
 * The manifest is written again with every label, so an app that died mid-workout leaves a
 * recording that can still be read. It is sent at the next launch.
 */
final class MotionRecorder: ObservableObject {
    private static let enabledKey = "recordMotion"

    @Published var enabled = UserDefaults.standard.bool(forKey: MotionRecorder.enabledKey) {
        didSet { UserDefaults.standard.set(enabled, forKey: MotionRecorder.enabledKey) }
    }
    @Published private(set) var recording = false
    /// The set a Start was pressed for (Recording.key), until its Done.
    @Published private(set) var openSet: String?

    private let motion = CMMotionManager()
    /// The samples arrive, and are written, one after another here.
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInitiated
        return q
    }()

    private var name = ""
    private var file: SampleFile?
    private var session: Event = [:]
    private var labels: [Event] = []
    private var startedAt = Date()
    private var startedUptime: TimeInterval = 0

    static let directory: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("recordings")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Seconds since boot, the clock Core Motion stamps its samples with.
    private static var uptime: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

    #if DEBUG
    /// The simulator has no motion sensor: "-OpenGymWatchFakeMotion" records a made-up wave instead.
    private static let fake = ProcessInfo.processInfo.arguments.contains("-OpenGymWatchFakeMotion")
    private var fakeTimer: DispatchSourceTimer?
    var available: Bool { motion.isDeviceMotionAvailable || MotionRecorder.fake }
    #else
    var available: Bool { motion.isDeviceMotionAvailable }
    #endif

    /* ---------- one recording ---------- */

    func begin(session: Event) {
        guard enabled, !recording, available else { return }
        startedAt = Date()
        startedUptime = MotionRecorder.uptime
        name = Recording.name(at: startedAt)
        guard let file = SampleFile(url("motion")) else { return }
        self.file = file
        self.session = session
        labels = []
        openSet = nil
        recording = true
        writeManifest()
        startMotion(into: file)
    }

    private func startMotion(into file: SampleFile) {
        let start = startedUptime
        #if DEBUG
        if MotionRecorder.fake {
            let timer = DispatchSource.makeTimerSource()
            timer.schedule(deadline: .now(), repeating: 1 / Recording.rate)
            timer.setEventHandler { [queue] in
                let t = MotionRecorder.uptime - start, wave = sin(t * .pi)
                queue.addOperation { file.append([t, wave * 0.4, 0, wave * 0.1, 0, -1, 0, wave * 2, 0, 0, 0, 0, 0, 1]) }
            }
            timer.resume()
            fakeTimer = timer
            return
        }
        #endif
        motion.deviceMotionUpdateInterval = 1 / Recording.rate
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { m, _ in
            guard let m = m else { return }
            let a = m.userAcceleration, g = m.gravity, r = m.rotationRate, q = m.attitude.quaternion
            file.append([m.timestamp - start, a.x, a.y, a.z, g.x, g.y, g.z, r.x, r.y, r.z, q.x, q.y, q.z, q.w])
        }
    }

    /// Stops and completes the manifest with the session's heart rate (WorkoutManager.heartSamples).
    func finish(heart: [(Date, Double)]) {
        guard recording else { return }
        motion.stopDeviceMotionUpdates()
        #if DEBUG
        fakeTimer?.cancel()
        fakeTimer = nil
        #endif
        queue.addOperation { [file] in file?.close() }
        queue.waitUntilAllOperationsAreFinished()
        writeManifest(heart: heart, complete: true)
        file = nil
        openSet = nil
        recording = false
    }

    /* ---------- the labels ---------- */

    func setStarted(_ w: ActiveWorkout, entry: Int, set: Int, side: String?, off: Double) {
        guard recording else { return }
        let now = Date()
        openSet = Recording.key(w, entry: entry, set: set, side: side)
        mark(Recording.setStart(w, entry: entry, set: set, side: side, at: now.timeIntervalSince1970 * 1000, off: off), at: now, in: w)
    }

    /// `tick`: the event that logs the set (SessionCore.tick), made just now. Returns its label.
    @discardableResult
    func setDone(_ tick: Event, in w: ActiveWorkout) -> Event? {
        guard recording, let entry = tick["entryIdx"] as? Int, let set = tick["setIdx"] as? Int else { return nil }
        let started = openSet != nil && openSet == Recording.key(w, entry: entry, set: set, side: tick["side"] as? String)
        guard let label = Recording.setEnd(tick, in: w, started: started) else { return nil }
        openSet = nil
        mark(label, at: Date(), in: w)
        return label
    }

    /// The reps counted on a set, `end` its label from setDone.
    func setCounted(_ end: Event, reps: Double) {
        guard recording else { return }
        mark(Recording.setReps(end, counted: reps), at: Date())
    }

    func restSkipped(off: Double) {
        guard recording else { return }
        let now = Date()
        mark(["type": "restSkip", "at": now.timeIntervalSince1970 * 1000 - off], at: now)
    }

    private func mark(_ label: Event, at now: Date, in w: ActiveWorkout? = nil) {
        // Opened by the phone before its workout arrived: the first label names it.
        if session.isEmpty, let w = w { session = Recording.session(w) }
        var label = label
        label["t"] = MotionRecorder.uptime - startedUptime - Date().timeIntervalSince(now)
        labels.append(label)
        writeManifest()
    }

    /* ---------- the files ---------- */

    private func url(_ ext: String) -> URL { MotionRecorder.directory.appendingPathComponent("\(name).\(ext)") }

    private func writeManifest(heart: [(Date, Double)] = [], complete: Bool = false) {
        let device = WKInterfaceDevice.current()
        let manifest: Event = [
            "format": Recording.format, "version": 1, "complete": complete,
            "rate": Recording.rate, "columns": Recording.columns, "dtype": "<f4",
            "start": (startedAt.timeIntervalSince1970 * 1000).rounded(),
            "end": (Date().timeIntervalSince1970 * 1000).rounded(),
            "device": ["model": device.model, "system": "\(device.systemName) \(device.systemVersion)",
                       "wrist": device.wristLocation == .left ? "left" : "right",
                       "crown": device.crownOrientation == .left ? "left" : "right"],
            "session": session, "events": labels,
            "heartRate": heart.filter { $0.0 >= startedAt }.map { [$0.0.timeIntervalSince(startedAt), $0.1] },
        ]
        guard let data = SafeJSON.data(manifest) else { return }
        try? data.write(to: url("json"), options: .atomic)
    }

    /// The files to send: every recording here but the one still running.
    func finished() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: MotionRecorder.directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { !recording || $0.deletingPathExtension().lastPathComponent != name }
    }
}

/// The samples of one recording, written about five seconds at a time. Only on the recorder's queue.
private final class SampleFile {
    private let handle: FileHandle
    private var buffer = Data()
    private static let flushBytes = Recording.sampleBytes * 500

    init?(_ url: URL) {
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else { return nil }
        self.handle = handle
    }

    func append(_ sample: [Double]) {
        sample.map { Float32($0) }.withUnsafeBufferPointer { buffer.append(Data(buffer: $0)) }
        if buffer.count >= SampleFile.flushBytes { flush() }
    }

    func close() {
        flush()
        try? handle.close()
    }

    private func flush() {
        try? handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}
