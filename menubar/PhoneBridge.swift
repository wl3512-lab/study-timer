// Phone bridge: the webcam sketch ("lock in, hands-free") tells the menu bar
// when it has seen your phone for 20 seconds in a row, so you notice even when
// the timer tab isn't on screen. Local only: 127.0.0.1:8779, nothing leaves the Mac.
//
//   POST /phone {"phone": true, "seconds": 12}  phone up for 12 s (sent every few seconds while
//                                  it lasts; without "seconds" it means 20 s, the old sketch)
//   POST /phone {"phone": false}  phone down
//   POST /away  {"away": true|false}  you left the camera / came back
//   GET  /session                 {"running", "focus", "remaining"}: the sketch's watch
//                                 mode keeps the camera on only during focus
//
// The menu bar ring turns yellow and pulses with "phone down?", and one
// notification goes out per phone stretch. With no news for 15 s it clears itself.

import AppKit
import Network
import UserNotifications

@MainActor
final class PhoneBridge {
    static let shared = PhoneBridge()
    static let port: UInt16 = 8779
    private(set) var alertUntil = Date.distantPast
    private var listener: NWListener?
    var onChange: (() -> Void)?
    /// What the timer is doing, for the sketch's watch mode (GET /session).
    var sessionInfo: (() -> [String: Any])?
    private(set) var lastWatcherPing = Date.distantPast
    /// A watch-mode sketch asked about the session in the last 10 s.
    var watcherAlive: Bool { Date().timeIntervalSince(lastWatcherPing) < 10 }

    private var phoneBase: (seconds: Double, at: Date)?
    private(set) var awayUntil = Date.distantPast
    /// Sends the "phone down?" notification. Tests swap it out.
    lazy var notifier: () -> Void = { [weak self] in self?.notify() }
    /// The clock the phone stretch is measured with. Tests swap it out.
    var now: () -> Date = Date.init
    private var notifiedThisStretch = false

    /// Seconds the phone has been up, while the sketch keeps reporting it.
    var phoneSeconds: Double? {
        let t = now()
        guard let b = phoneBase, t < alertUntil else { return nil }
        return b.seconds + t.timeIntervalSince(b.at)
    }
    /// 15 s or more: the orb is angry and the menu bar says "phone down?".
    var isAlert: Bool { (phoneSeconds ?? 0) >= 15 }
    var isAway: Bool { Date() < awayUntil }

    func start() {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: Self.port),
              let l = try? NWListener(using: params, on: port) else {
            NSLog("Study Timer: phone bridge could not open port \(Self.port)")
            return
        }
        l.newConnectionHandler = { conn in
            conn.start(queue: .main)
            PhoneBridge.read(conn, buffer: Data())
        }
        l.start(queue: .main)
        listener = l
    }

    func set(phone: Bool, seconds: Double? = nil) {
        if phone {
            if phoneSeconds == nil { notifiedThisStretch = false }   // the last stretch timed out
            phoneBase = (seconds ?? 20, now())
            alertUntil = now().addingTimeInterval(15)       // clears itself with no news for 15 s
        } else {
            notifiedThisStretch = false
            alertUntil = .distantPast
            phoneBase = nil
            if Bundle.main.bundleIdentifier != nil {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["phone-down"])
            }
        }
        poll()
        onChange?()
    }

    /// One notification per phone stretch, once it reaches 15 s. Called on every
    /// message and from the app's 0.5 s timer, since the count runs between messages.
    func poll() {
        guard phoneSeconds != nil else { notifiedThisStretch = false; return }
        if isAlert && !notifiedThisStretch {
            notifiedThisStretch = true
            notifier()
        }
    }

    func set(away: Bool) {
        awayUntil = away ? Date().addingTimeInterval(15) : .distantPast
        onChange?()
    }

    private func notify() {
        let content = UNMutableNotificationContent()
        content.title = "phone down?"
        content.body = "Your phone's been up for 15 seconds. Your focus timer is still going."
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "phone-down", content: content, trigger: nil))
    }

    /// When a focus round starts and nothing is watching yet, open the sketch
    /// in watch mode (a small Chrome window). It turns the camera on only during focus.
    static let watchURL = "https://wl3512-lab.github.io/ml-arts-lock-in-handsfree/sketch/?watch=1"
    private var lastOpen = Date.distantPast
    func openWatcherIfNeeded() {
        guard !watcherAlive, Date().timeIntervalSince(lastOpen) > 60 else { return }
        lastOpen = Date()
        if FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app") {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            // -g: open behind whatever you're working in (no focus steal). Small and
            // tucked into the bottom-right corner; the page keeps watching off-screen
            // because its loop runs on a worker timer, not on drawing.
            let w = 220, h = 260
            var pos = ""
            if let s = NSScreen.main {
                let vf = s.visibleFrame, full = s.frame
                let x = Int(vf.maxX) - w - 12
                let y = Int(full.maxY - vf.minY) - h - 12   // Chrome uses top-left origin
                pos = "--window-position=\(x),\(y)"
            }
            p.arguments = ["-g", "-na", "Google Chrome", "--args", "--app=\(Self.watchURL)",
                           "--window-size=\(w),\(h)"] + (pos.isEmpty ? [] : [pos])
            try? p.run()
        } else if let url = URL(string: Self.watchURL) {
            NSWorkspace.shared.open(url)
        }
    }

    static let traceURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StudyTimerBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sketch-trace.jsonl")
    }()

    /// ~/Pictures/lock in training/<label>/  (upload the folder into that Teachable Machine class)
    nonisolated static func saveFrame(_ body: String, label: String) {
        guard let comma = body.firstIndex(of: ","),
              let data = Data(base64Encoded: String(body[body.index(after: comma)...])) else { return }
        let dir = URL(fileURLWithPath: NSHomeDirectory() + "/Pictures/lock in training/" + label, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        try? data.write(to: dir.appendingPathComponent("\(label) \(f.string(from: Date())).jpg"))
    }

    nonisolated static func appendTrace(_ body: String) {
        guard !body.isEmpty, var data = body.data(using: .utf8) else { return }
        if data.last != 0x0A { data.append(0x0A) }
        if let h = try? FileHandle(forWritingTo: traceURL) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: traceURL) }
    }

    // ----- a very small HTTP server -----

    nonisolated private static func read(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, done, error in
            var buf = buffer
            if let data { buf.append(data) }
            guard let text = String(data: buf, encoding: .utf8), let split = text.range(of: "\r\n\r\n") else {
                if done || error != nil || buf.count > 1_048_576 { conn.cancel() } else { read(conn, buffer: buf) }
                return
            }
            let head = String(text[..<split.lowerBound])
            let body = String(text[split.upperBound...])
            let length = head.split(separator: "\r\n")
                .first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
            if body.utf8.count < length && !done && error == nil { read(conn, buffer: buf); return }

            let first = head.split(separator: "\r\n").first.map(String.init) ?? ""
            var status = "204 No Content"
            var json: String?
            if first.hasPrefix("GET /session") {
                status = "200 OK"
                let info: [String: Any] = MainActor.assumeIsolated {
                    PhoneBridge.shared.lastWatcherPing = Date()
                    return PhoneBridge.shared.sessionInfo?() ?? ["running": false, "focus": false]
                }
                json = (try? JSONSerialization.data(withJSONObject: info)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            } else if first.hasPrefix("POST /frame") {
                // ?collect=<label>: a webcam photo for Teachable Machine training
                let label = first.components(separatedBy: "label=").dropFirst().first?
                    .prefix { $0.isLetter } ?? "working"
                PhoneBridge.saveFrame(body, label: String(label))
            } else if first.hasPrefix("POST /trace") {
                // the sketch's ?trace=1 test log: one JSON line per reading
                PhoneBridge.appendTrace(body)
            } else if first.hasPrefix("POST /phone") {
                let obj = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
                if let phone = obj?["phone"] as? Bool {
                    let seconds = obj?["seconds"] as? Double
                    DispatchQueue.main.async { MainActor.assumeIsolated { PhoneBridge.shared.set(phone: phone, seconds: seconds) } }
                } else { status = "400 Bad Request" }
            } else if first.hasPrefix("POST /away") {
                let obj = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
                if let away = obj?["away"] as? Bool {
                    DispatchQueue.main.async { MainActor.assumeIsolated { PhoneBridge.shared.set(away: away) } }
                } else { status = "400 Bad Request" }
            } else if !first.hasPrefix("OPTIONS") {
                status = "404 Not Found"
            }
            let reply = "HTTP/1.1 \(status)\r\n"
                + "Access-Control-Allow-Origin: *\r\n"
                + "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
                + "Access-Control-Allow-Headers: Content-Type\r\n"
                + "Access-Control-Allow-Private-Network: true\r\n"
                + (json != nil ? "Content-Type: application/json\r\nCache-Control: no-store\r\n" : "")
                + "Content-Length: \(json?.utf8.count ?? 0)\r\nConnection: close\r\n\r\n" + (json ?? "")
            conn.send(content: Data(reply.utf8), completion: .contentProcessed { _ in conn.cancel() })
        }
    }
}

// ===== Bridge tests (called from runTests) =====

@MainActor
func runBridgeTests(_ check: (String, Bool) -> Void) {
    let b = PhoneBridge.shared
    var fired = 0
    let saved = b.notifier
    b.notifier = { fired += 1 }
    b.set(phone: true, seconds: 10)
    check("phone 10 s: counting, not angry yet", (b.phoneSeconds.map { abs($0 - 10) < 0.5 } ?? false) && !b.isAlert && fired == 0)
    b.set(phone: true, seconds: 16)
    check("phone 16 s: angry + one notification", b.isAlert && fired == 1)
    b.set(phone: true, seconds: 19)
    check("same stretch: still one notification", fired == 1)
    b.set(phone: false)
    check("phone down clears it", b.phoneSeconds == nil && !b.isAlert)
    b.set(phone: true, seconds: nil)
    check("old sketch message (no seconds) counts as 20 s", b.isAlert && fired == 2)
    b.set(phone: false)
    b.set(away: true)
    check("away on", b.isAway)
    b.set(away: false)
    check("away off", !b.isAway)

    // The new sketch reports every 3 s; 15 s is crossed between messages.
    var t = Date()
    b.now = { t }
    fired = 0
    for s in stride(from: 3.0, through: 24.0, by: 3.0) {
        b.set(phone: true, seconds: s)
        t += 1.5; b.poll()
        t += 1.5; b.poll()
    }
    check("seconds every 3 s up to 24: exactly one notification", fired == 1)
    t += 16; b.poll()
    check("no news for 15 s: stretch over", b.phoneSeconds == nil)
    b.set(phone: true, seconds: 16)
    check("next stretch notifies again", fired == 2)
    b.set(phone: false)
    b.now = Date.init
    b.notifier = saved
}
