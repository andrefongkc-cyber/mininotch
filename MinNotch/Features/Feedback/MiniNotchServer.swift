import Foundation

/// MiniNotch's own small server on Vercel (`server/` in the repository): the update feed, which
/// counts copies as they check, and the place feedback is sent. `SUFeedURL` in `Config/Info.plist`
/// must name the same host.
enum MiniNotchServer {
    static let host = "mininotch.vercel.app"
    static let feedbackURL = URL(string: "https://\(host)/api/feedback")!
}

/// The random number this copy is counted by, made the first time it is asked for and kept in the
/// standard defaults. It is sixteen hex digits from the system's random generator and says nothing
/// about the person or the Mac; reinstalling keeps it, deleting MiniNotch's preferences makes a new
/// one. Sent only with update checks, only while Settings > About > Count This Copy is on.
enum CopyIdentifier {
    private static let key = "stats.copyID"

    static var current: String {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: key), saved.count == 16, saved.allSatisfy(\.isHexDigit) {
            return saved
        }
        let made = (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        defaults.set(made, forKey: key)
        return made
    }
}
