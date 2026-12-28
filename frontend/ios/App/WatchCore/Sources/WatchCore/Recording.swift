import Foundation

/*
 * What a motion recording is made of (Watch/MotionRecorder.swift, read by ml/read_recording.py):
 * its name, the columns of its samples, and the labels that say when each set began and ended.
 */
enum Recording {
    static let format = "opengym-watch-motion"
    static let rate = 100.0
    /// One sample: `t` in seconds since the recording began, user acceleration and gravity (g),
    /// rotation rate (rad/s), attitude quaternion. Little-endian float32, no header.
    static let columns = ["t", "ax", "ay", "az", "gx", "gy", "gz", "rx", "ry", "rz", "qx", "qy", "qz", "qw"]
    static let sampleBytes = columns.count * MemoryLayout<Float32>.size

    /// "opengym-20261017-181500", in the watch's own time zone. The phone and the server take no other names.
    static func name(at date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyyMMdd-HHmmss"
        return "opengym-" + f.string(from: date)
    }

    /// The workout a recording belongs to, for its manifest.
    static func session(_ w: ActiveWorkout) -> Event {
        ["id": w.id ?? "", "name": w.name, "unit": w.unit]
    }

    /// Which set (and side) a Start was pressed for: a Done for any other one was not started here.
    static func key(_ w: ActiveWorkout, entry ei: Int, set si: Int, side: String?) -> String? {
        guard w.entries.indices.contains(ei), w.entries[ei].sets.indices.contains(si) else { return nil }
        return SessionCore.rowKey(sid: w.entries[ei].sets[si].sid, entry: ei, exId: w.entries[ei].id, set: si, side: side)
    }

    /// The label of a set's Start, with the target it was started for.
    static func setStart(_ w: ActiveWorkout, entry ei: Int, set si: Int, side: String?, at: Double, off: Double) -> Event {
        let row = w.entries[ei].sets[si]
        let target = row.activeNumbers
        return label("setStart", w, entry: ei, set: si, side: side, w: target.w, r: target.r, sec: row.sec, at: at - off)
    }

    /// The label of a set's Done, from the event that logs it (SessionCore.tick): the numbers
    /// logged, and the time the phone keeps on the set (its own clock: `at` less `off`), which
    /// joins the label to the set in a backup.
    static func setEnd(_ tick: Event, in w: ActiveWorkout, started: Bool) -> Event? {
        guard let ei = tick["entryIdx"] as? Int, let si = tick["setIdx"] as? Int, let at = tick["at"] as? Double,
              w.entries.indices.contains(ei), w.entries[ei].sets.indices.contains(si) else { return nil }
        var out = label("setEnd", w, entry: ei, set: si, side: tick["side"] as? String, w: tick["w"] as? Double,
                        r: tick["r"] as? Double, sec: tick["sec"] as? Double, at: at - (tick["off"] as? Double ?? 0))
        out["started"] = started
        return out
    }

    /// The reps the lifter counted on a set, asked after its Done with no number filled in: the
    /// set's setEnd label again, with that count, and what Done had logged as `logged`. The same
    /// `at` joins the two. Only these reps are known to be counted; a setEnd's may be the target.
    static func setReps(_ end: Event, counted: Double) -> Event {
        var out = end
        out["type"] = "setReps"
        out["logged"] = end["reps"]
        out["reps"] = counted
        out["started"] = nil
        out["t"] = nil
        return out
    }

    private static func label(_ type: String, _ w: ActiveWorkout, entry ei: Int, set si: Int, side: String?,
                              w weight: Double?, r: Double?, sec: Double?, at: Double) -> Event {
        let e = w.entries[ei]
        let place = SetNav.place(e, si)
        var out: Event = [
            "type": type, "at": at, "exId": e.id, "exercise": e.name, "mode": e.mode, "unit": e.weightUnit(w.unit),
            "idx": ei, "i": si, "set": place.n, "sets": place.of, "warmup": e.sets[si].warmup,
        ]
        if let side = side { out["side"] = side }
        if let weight = weight { out["w"] = weight }
        if let r = r { out["reps"] = r }
        if let sec = sec { out["sec"] = sec }
        return out
    }
}
