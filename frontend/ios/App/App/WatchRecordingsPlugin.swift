import Capacitor
import CryptoKit
import Foundation

/**
 * The motion recordings the Apple Watch app sends after a workout (Watch/MotionRecorder.swift),
 * for lib/watch-recordings.js. Two files each, <name>.motion and <name>.json, which arrive as
 * separate transfers.
 *
 *   const WatchRecordings = registerPlugin('WatchRecordings')
 *   await WatchRecordings.list()                               // { files: [{ name, uri, bytes }] }
 *   await WatchRecordings.upload({ base, headers, chunkBytes }) // { uploaded, remaining, error }
 *   await WatchRecordings.clear()
 *   WatchRecordings.addListener('received', () => {})
 *
 * The page hands over the server with every upload and nothing of it is kept here, so a phone
 * that was signed out sends nothing on to the account it had.
 */
@objc(WatchRecordingsPlugin)
public class WatchRecordingsPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "WatchRecordingsPlugin"
    public let jsName = "WatchRecordings"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "list", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "upload", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clear", returnType: CAPPluginReturnPromise),
    ]
    private let uploader = RecordingUploader()

    override public func load() {
        NotificationCenter.default.addObserver(self, selector: #selector(received), name: RecordingFiles.received, object: nil)
    }

    @objc private func received() { notifyListeners("received", data: [:]) }

    @objc func list(_ call: CAPPluginCall) {
        call.resolve(["files": RecordingFiles.all().map { url -> [String: Any] in
            ["name": url.lastPathComponent, "uri": url.absoluteString,
             "bytes": (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0]
        }])
    }

    @objc func upload(_ call: CAPPluginCall) {
        guard let base = call.getString("base"), let url = URL(string: base),
              let chunkBytes = call.getInt("chunkBytes"), chunkBytes > 0 else {
            call.reject("base and chunkBytes are needed")
            return
        }
        let server = RecordingUploader.Server(base: url, headers: call.getObject("headers") as? [String: String] ?? [:], chunkBytes: chunkBytes)
        Task {
            let result = await uploader.run(server)
            call.resolve(["uploaded": result.uploaded, "remaining": RecordingFiles.complete().count, "error": result.error ?? NSNull()])
        }
    }

    @objc func clear(_ call: CAPPluginCall) {
        RecordingFiles.all().forEach { try? FileManager.default.removeItem(at: $0) }
        call.resolve()
    }
}

/// The recordings on this phone.
enum RecordingFiles {
    /// A file from the watch is here.
    static let received = Notification.Name("OpenGymWatchRecordingReceived")

    private static let directory: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("watch-recordings")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func url(_ name: String, _ ext: String) -> URL { directory.appendingPathComponent("\(name).\(ext)") }

    static func all() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The names whose two files are both here, oldest first.
    static func complete() -> [String] {
        let files = all()
        let motions = Set(files.filter { $0.pathExtension == "motion" }.map { $0.deletingPathExtension().lastPathComponent })
        return files.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }.filter(motions.contains)
    }

    /// Takes a transferred file over. Moved before this returns: iOS deletes its copy after that.
    static func take(_ file: URL, named name: String) {
        guard name.range(of: #"^opengym-\d{8}-\d{6}\.(motion|json)$"#, options: .regularExpression) != nil else { return }
        let target = directory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: file, to: target)
            NotificationCenter.default.post(name: received, object: nil)
        } catch {
            NSLog("openGym watch: recording \(name) not kept: \(error.localizedDescription)")
        }
    }

    static func remove(_ name: String) {
        for ext in ["motion", "json"] { try? FileManager.default.removeItem(at: url(name, ext)) }
    }
}

/**
 * Sends the recordings to the paired server (api/recordings.js): the motion file in chunks,
 * resumed from what the server already holds, then the manifest with the file's size and sha256.
 * A recording leaves the phone only once the server has said it has it.
 */
actor RecordingUploader {
    struct Server {
        let base: URL
        let headers: [String: String]
        let chunkBytes: Int
    }

    private struct Refused: LocalizedError {
        let status: Int
        let code: String
        var errorDescription: String? { "HTTP \(status) \(code)" }
    }

    /// Whether the next recording would fail the same way: no network, signed out, the server down
    /// or full. One the server refuses, or whose files are damaged, does not hold up the others.
    private static func stopsAll(_ error: Error) -> Bool {
        guard let refused = error as? Refused else { return error is URLError }
        return ![400, 409, 413, 422].contains(refused.status)
    }

    private var running = false

    func run(_ server: Server) async -> (uploaded: Int, error: String?) {
        guard !running else { return (0, "busy") }
        running = true
        defer { running = false }
        var uploaded = 0
        var failed: String?
        for name in RecordingFiles.complete() {
            do {
                try await upload(name, to: server)
                RecordingFiles.remove(name)
                uploaded += 1
            } catch {
                failed = error.localizedDescription
                if Self.stopsAll(error) { break }
            }
        }
        return (uploaded, failed)
    }

    private func upload(_ name: String, to server: Server) async throws {
        let motion = try Data(contentsOf: RecordingFiles.url(name, "motion"), options: .mappedIfSafe)
        if motion.isEmpty { return }   // the watch app died before its first samples were written
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: RecordingFiles.url(name, "json")))

        var offset = 0
        while offset < motion.count {
            let end = min(offset + server.chunkBytes, motion.count)
            let (status, body) = try await post(motion.subdata(in: offset..<end), type: "application/octet-stream",
                                                to: "/api/recordings/\(name)/chunk?offset=\(offset)", on: server)
            let code = body["code"] as? String ?? ""
            if status == 409, code == "exists" { return }   // finished before, its answer lost on the way
            // 200 and "offset" both say how much the server holds: go on from there.
            guard status == 200 || (status == 409 && code == "offset"),
                  let held = body["size"] as? Int, held != offset else { throw Refused(status: status, code: code) }
            offset = held
        }

        let sha256 = SHA256.hash(data: motion).map { String(format: "%02x", $0) }.joined()
        let finish = try JSONSerialization.data(withJSONObject: ["manifest": manifest, "size": motion.count, "sha256": sha256])
        let (status, body) = try await post(finish, type: "application/json", to: "/api/recordings/\(name)/finish", on: server)
        guard status == 200 else { throw Refused(status: status, code: body["code"] as? String ?? "") }
    }

    private func post(_ body: Data, type: String, to path: String, on server: Server) async throws -> (Int, [String: Any]) {
        let base = server.base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        for (field, value) in server.headers { request.setValue(value, forHTTPHeaderField: field) }
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.upload(for: request, from: body)
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, answer ?? [:])
    }
}
