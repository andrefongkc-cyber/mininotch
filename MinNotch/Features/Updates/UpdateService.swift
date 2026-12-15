import AppKit
import Observation
import Sparkle

/// Finds and installs new versions of MiniNotch, with Sparkle.
///
/// The feed is `appcast.xml` in the repository (`SUFeedURL` in `Config/Info.plist`), and each of
/// its entries points at the DMG on that version's GitHub release. An update is only installed if
/// it carries a signature from the key whose public half is `SUPublicEDKey`, and, because releases
/// are signed with the same Apple team, if the new app's code signature matches this one's.
///
/// Sparkle does its own networking, the one exception to `BoundedHTTPClient`: it fetches the feed
/// and the DMG over HTTPS and refuses anything its signature check does not pass. With checking
/// on, that is one small file every three hours on the hour by the Mac's clock (12, 3, 6, 9), or
/// as Settings > About > How Often says, from MiniNotch's server (`MiniNotchServer`), which counts copies in use by the random number
/// and version `feedParameters` adds while Count This Copy is on. Nothing about the Mac or its user
/// is sent.
///
/// Not started in a Debug build. A development copy shares the bundle identifier with the real
/// app, so it would otherwise offer to replace itself with the last release. `--check-update` runs
/// a whole update end to end, against a local feed and under a separate bundle identifier.
@Observable
@MainActor
final class UpdateService: NSObject {
    /// False in a Debug build, where updates are left to Xcode.
    private(set) var isAvailable = false

    /// Sparkle's own preference, which it keeps in the defaults, mirrored so Settings redraws.
    var checksAutomatically = false {
        didSet {
            if let updater = controller?.updater, updater.automaticallyChecksForUpdates != checksAutomatically {
                updater.automaticallyChecksForUpdates = checksAutomatically
            }
        }
    }

    /// Settings > About > How Often, as seconds between checks. Checks fall on the Mac's clock,
    /// not a stretch after the last one (`CheckSchedule`): every 3 hours is 12, 3, 6 and 9, AM and
    /// PM. Kept in the standard defaults under `updates.clockInterval`.
    var checkInterval: TimeInterval = UpdateService.defaultInterval {
        didSet {
            UserDefaults.standard.set(checkInterval, forKey: Self.intervalKey)
            checkIfDue()
        }
    }

    static let defaultInterval: TimeInterval = 3 * 3600
    private static let intervalKey = "updates.clockInterval"

    /// Every choice lands on the clock. The user chose clock times on 2026-12-14 ("based on the time
    /// of day"), which is MiniNotch's own timer driving Sparkle, so the hour is no longer Sparkle's
    /// floor; it stays the shortest choice anyway.
    static let intervalChoices: [(seconds: TimeInterval, title: String)] = [
        (3600, "Every Hour, on the Hour"),
        (3 * 3600, "Every 3 Hours (12, 3, 6, 9)"),
        (6 * 3600, "Every 6 Hours (12, 6)"),
        (12 * 3600, "Twice a Day (12 AM, 12 PM)"),
        (86400, "Every Day at 9 AM"),
        (7 * 86400, "Every Monday at 9 AM"),
    ]

    /// Settings > About > New Versions: install a new version without asking, or ask first with a
    /// window listing what is new (Sparkle's own, showing the release notes from the feed). Sparkle
    /// keeps it in the defaults (`SUAutomaticallyUpdate`).
    var installsAutomatically = false {
        didSet {
            if let updater = controller?.updater, updater.automaticallyDownloadsUpdates != installsAutomatically {
                updater.automaticallyDownloadsUpdates = installsAutomatically
            }
        }
    }

    /// Whether relaunching now would interrupt something: the notch open, a timer or the stopwatch
    /// running, none of which survives a restart. `AppEnvironment` answers it.
    @ObservationIgnored var isBusy: (() -> Bool)?

    /// Settings > About > Count This Copy. `AppEnvironment` answers it.
    @ObservationIgnored var countsThisCopy: (() -> Bool)?

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var pendingInstall: (() -> Void)?
    @ObservationIgnored private var installRetry: Timer?
    @ObservationIgnored private var clock: Timer?

    func start() {
        #if DEBUG
        isAvailable = false
        #else
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        let updater = controller.updater
        // How Often used to be Sparkle's interval. Carry a choice made there across once, then
        // push Sparkle's own timer out to a week: the clock below checks long before it fires, and
        // every check resets it. Its automatic checking stays on, because that is what lets a
        // background check download and install by itself.
        let saved = UserDefaults.standard.object(forKey: Self.intervalKey) as? Double
        let interval = saved ?? (updater.updateCheckInterval < Self.sparkleInterval ? updater.updateCheckInterval : Self.defaultInterval)
        updater.updateCheckInterval = Self.sparkleInterval
        controller.startUpdater()
        checksAutomatically = updater.automaticallyChecksForUpdates
        checkInterval = Self.intervalChoices.min { abs($0.seconds - interval) < abs($1.seconds - interval) }?.seconds ?? Self.defaultInterval
        installsAutomatically = updater.automaticallyDownloadsUpdates
        isAvailable = true

        // Once a minute is plenty to land within a minute of the hour, and costs nothing; waking
        // from sleep checks straight away if a time was missed while asleep.
        clock = Timer.onMain(every: 60) { [weak self] in self?.checkIfDue() }
        clock?.tolerance = 10
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        #endif
    }

    /// Sparkle's own schedule, kept only as a backstop behind the clock.
    private static let sparkleInterval: TimeInterval = 7 * 86400

    /// Checks in the background if the last check was before the most recent time on the clock,
    /// which covers the hour arriving, a Mac that slept through it, and MiniNotch launching after it.
    private func checkIfDue(now: Date = Date()) {
        guard let updater = controller?.updater, checksAutomatically,
              updater.canCheckForUpdates, !updater.sessionInProgress else { return }
        let due = CheckSchedule.latest(every: checkInterval, atOrBefore: now)
        if let last = updater.lastUpdateCheckDate, last >= due { return }
        updater.checkForUpdatesInBackground()
    }

    /// Checks now and shows the result, whatever it is, including that there is nothing new.
    func checkForUpdates() {
        guard let controller else { return }
        // The answer is a window, and an app without a Dock icon is never in front on its own.
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }
}

extension UpdateService: SPUUpdaterDelegate {
    /// Added to the feed's address on every check: `id`, this copy's random number, and `v`, its
    /// version, which is how the server counts copies in use. Nothing while Count This Copy is off.
    /// Sparkle asks for these on the main thread.
    nonisolated func feedParameters(for updater: SPUUpdater, sendingSystemProfile sendingProfile: Bool) -> [[String: String]] {
        MainActor.assumeIsolated {
            guard countsThisCopy?() ?? true else { return [] }
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            return [
                ["key": "id", "value": CopyIdentifier.current, "displayKey": "Copy", "displayValue": "random number"],
                ["key": "v", "value": version, "displayKey": "Version", "displayValue": version],
            ]
        }
    }

    /// With Install Automatically on, Sparkle has downloaded the update and would install it when
    /// MiniNotch quits, which for an app in the background can be days. This installs and relaunches
    /// as soon as nothing would be interrupted, checking again each minute until then; the What's New
    /// window then says what changed. A forced update (`sparkle:criticalUpdate` in the feed, from
    /// `Scripts/force-update.sh`) installs at once, open notch or running timer or not: forcing it
    /// means it matters more than either.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        guard installsAutomatically else { return false }
        if item.isCriticalUpdate {
            installRetry?.invalidate()
            installRetry = nil
            pendingInstall = nil
            immediateInstallHandler()
            return true
        }
        pendingInstall = immediateInstallHandler
        installWhenIdle()
        return true
    }

    private func installWhenIdle() {
        installRetry?.invalidate()
        installRetry = nil
        guard let install = pendingInstall else { return }
        if isBusy?() == true {
            installRetry = Timer.onMain(every: 60) { [weak self] in self?.installWhenIdle() }
            return
        }
        pendingInstall = nil
        install()
    }
}

extension UpdateService: @preconcurrency SPUStandardUserDriverDelegate {
    /// MiniNotch runs in the background, so a scheduled check that finds something must bring its
    /// window forward itself; saying so also stops Sparkle warning that a background app should.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Asking to be activated is not enough: since macOS 14 an app in the background is refused
    /// focus it did not get from a click, and Sparkle then shows the update window as an inactive
    /// app's window, behind whatever is in front, where nobody sees it. So once Sparkle has shown
    /// it (just after this returns), its window is ordered in front of every app's regardless.
    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard handleShowingUpdate else { return }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            Self.bringUpdateWindowForward()
        }
    }

    /// Sparkle's update window, found by its controller's class, since Sparkle does not hand it out.
    static func bringUpdateWindowForward() {
        for window in NSApp.windows where window.windowController.map({ String(describing: type(of: $0)) }) == "SUUpdateAlert" {
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.orderFrontRegardless()
            window.makeKey()
        }
    }
}

/// The times on the Mac's clock that updates are checked at: whole hours that divide the day
/// (1, 3, 6 or 12, counted from midnight), 9 AM every day, or 9 AM every Monday.
enum CheckSchedule {
    static func latest(every interval: TimeInterval, atOrBefore now: Date, calendar: Calendar = .current) -> Date {
        let hours = Int((interval / 3600).rounded())
        let midnight = calendar.startOfDay(for: now)
        if hours < 24 {
            let step = max(1, hours)
            let hour = calendar.component(.hour, from: now)
            return calendar.date(bySettingHour: hour - hour % step, minute: 0, second: 0, of: now) ?? midnight
        }
        let nineToday = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now) ?? midnight
        if hours < 7 * 24 {
            return nineToday <= now ? nineToday : calendar.date(byAdding: .day, value: -1, to: nineToday) ?? nineToday
        }
        // Weekly: the latest Monday at 9 AM.
        var monday = nineToday
        while calendar.component(.weekday, from: monday) != 2 || monday > now {
            monday = calendar.date(byAdding: .day, value: -1, to: monday) ?? monday
        }
        return monday
    }
}
