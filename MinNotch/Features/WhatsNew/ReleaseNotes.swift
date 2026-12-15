import AppKit
import SwiftUI

/// One change a user can see, with where to find it.
struct ReleaseNote: Identifiable {
    var symbol: String
    var title: String
    var detail: String
    /// Where to find it or how to turn it on. Nil when there is nothing to do.
    var howTo: String?

    var id: String { title }
}

/// What changed in one release, in the words someone using the app would use.
///
/// Written for users, not for this repository: nothing internal, only what they will notice,
/// and for anything new, where it is and how to switch it on. Keep each note to a sentence or
/// two; the window is read once, at launch, by someone who wanted the app and not a document.
struct ReleaseNotes {
    /// Identifies the release. The window shows again whenever this changes, so change it for
    /// every release that gets notes, even one whose version number was forgotten.
    var id: String
    var version: String
    var added: [ReleaseNote]
    var improved: [ReleaseNote]
    var removed: [ReleaseNote]

    static let latest = ReleaseNotes(
        id: "0.8.3",
        version: "0.8.3",
        added: [
            ReleaseNote(
                symbol: "cpu",
                title: "A Bigger System Tab",
                detail: "Expand the System tab to see which apps use the most processor, graphics and memory, with a button to quit them, plus what has drained the battery since you unplugged, battery health, memory pressure, storage, heat, fans, power and uptime.",
                howTo: "The expand button beside the battery in the System tab."
            ),
            ReleaseNote(
                symbol: "bubble.left.and.text.bubble.right",
                title: "Send Feedback",
                detail: "Tell me what works, what doesn't and what you'd like, from inside the app. Add an email only if you'd like a reply.",
                howTo: "Send Feedback… in the menu bar icon's menu, or Settings > About."
            ),
            ReleaseNote(
                symbol: "rectangle.on.rectangle.slash",
                title: "Focus Keeps You on Your Desktop",
                detail: "While Focus is on, swiping to another desktop, Control with the arrow or number keys, and the Mission Control key are held back. It needs Accessibility, and asks the first time.",
                howTo: "Focus in the Timer tab's header."
            ),
            ReleaseNote(
                symbol: "book",
                title: "Study Notes",
                detail: "A tab for notes of your own, written in a simple Markdown file on your Mac, with buttons that jump between sections.",
                howTo: "Settings > Shelf & Notes > Show Study Notes."
            ),
        ],
        improved: [
            ReleaseNote(
                symbol: "quote.bubble",
                title: "Lyrics in Time",
                detail: "Lyrics light up a line at a time, songs the timing fix has not measured yet start closer to right, and the full lyrics list has buttons to move a song's lyrics earlier or later.",
                howTo: "Word by word is still there: Settings > Music > Light Up Each Word."
            ),
            ReleaseNote(
                symbol: "macwindow.on.rectangle",
                title: "Pop-Outs Go Anywhere",
                detail: "The pop-out player and timer can be dragged anywhere on the screen, right up to the menu bar, and stay on it.",
                howTo: nil
            ),
            ReleaseNote(
                symbol: "arrow.down.circle",
                title: "Updates on the Hour",
                detail: "MiniNotch checks for updates by your Mac's clock, every 3 hours on the hour unless you change it, and an important fix installs as soon as it arrives. Each check carries a random number this copy made up and its version, so it's known how many people use MiniNotch; nothing about you or your Mac.",
                howTo: "Settings > About > How Often, and Count This Copy to turn the number off."
            ),
        ],
        removed: [
            ReleaseNote(
                symbol: "text.viewfinder",
                title: "Answers",
                detail: "Read Screen and the Answers tab are gone.",
                howTo: nil
            ),
        ]
    )
}

extension ReleaseNotes {
    /// Every release newer than `seenID`, newest first. A seen release this build does not know
    /// (nil, or from a build with notes that were never kept) gets the latest alone, rather than
    /// the whole history back to 0.2.
    static func since(_ seenID: String?) -> [ReleaseNotes] {
        guard let seenID, let index = history.firstIndex(where: { $0.id == seenID }) else { return [latest] }
        return Array(history.prefix(index))
    }
}

/// Shows the release notes once per release, at launch.
///
/// Not on a first launch: someone who has just installed the app has nothing to compare it to,
/// and gets the tutorial instead, so the release they installed is marked as seen. Closing the
/// window any way counts as having seen it.
@MainActor
final class WhatsNewCoordinator: NSObject, NSWindowDelegate {
    private static let seenKey = "whatsNew.seenRelease"

    private let defaults: UserDefaults
    private var window: NSWindow?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var shouldPresent: Bool {
        defaults.string(forKey: Self.seenKey) != ReleaseNotes.latest.id
    }

    /// The releases to show at launch: every one since the last seen, so skipping versions skips
    /// nothing. The menu bar's What's New passes no seen release and gets the latest alone.
    var unseen: [ReleaseNotes] {
        ReleaseNotes.since(defaults.string(forKey: Self.seenKey))
    }

    func markSeen() {
        defaults.set(ReleaseNotes.latest.id, forKey: Self.seenKey)
    }

    /// Shows `releases`, newest first; the latest alone when nil.
    func present(_ releases: [ReleaseNotes]? = nil) {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let window = Self.makeWindow(releases: releases ?? [.latest], onClose: { [weak self] in self?.window?.close() })
        window.delegate = self
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    /// Builds the window without showing it. Shared with `--capture-whats-new`.
    static func makeWindow(releases: [ReleaseNotes] = [.latest], onClose: @escaping () -> Void) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: WhatsNewView.size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "What's New in MiniNotch"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: WhatsNewView(releases: releases, onClose: onClose))
        window.setContentSize(WhatsNewView.size)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        markSeen()
        window = nil
    }
}
