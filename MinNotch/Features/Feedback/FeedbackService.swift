import Foundation
import Observation

/// Sends what someone writes in the Send Feedback window to MiniNotch's server, and nothing else:
/// the message, a reply address only if they typed one, and the MiniNotch and macOS versions only
/// if the box for them is ticked. Nothing is sent until they press Send.
@Observable
@MainActor
final class FeedbackService {
    enum State: Equatable {
        case editing
        case sending
        case sent
        case failed
    }

    var message = ""
    var email = ""
    var includesVersions = true
    private(set) var state: State = .editing

    @ObservationIgnored private let http = BoundedHTTPClient(
        maxBytes: 4096,
        allowedHosts: [MiniNotchServer.host],
        timeout: 15
    )

    static let maximumLength = 5000

    var canSend: Bool {
        !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && state != .sending
    }

    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    static var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    func send() {
        guard canSend else { return }
        var payload: [String: String] = ["message": String(message.prefix(Self.maximumLength))]
        let reply = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !reply.isEmpty { payload["email"] = String(reply.prefix(200)) }
        if includesVersions {
            payload["version"] = Self.appVersion
            payload["macos"] = Self.macOSVersion
        }
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        state = .sending
        http.fetch(MiniNotchServer.feedbackURL, headers: ["Content-Type": "application/json"], body: body) { data in
            let ok = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["ok"] as? Bool == true
            Task { @MainActor in self.finish(ok) }
        }
    }

    private func finish(_ ok: Bool) {
        state = ok ? .sent : .failed
        if ok {
            message = ""
        }
    }

    /// Back to a blank form, for the window opening again after a message went.
    func reset() {
        if state == .sent || state == .failed { state = .editing }
    }
}
