#if DEBUG
import AppKit
import Observation
import Security
import SwiftUI

/// The owner's admin panel: how many people use MiniNotch and on which versions, what this copy is,
/// what the latest release is, how many copies have updated to it, and what on this Mac is not
/// public yet. Debug builds only, from the top bar's What's New menu, so it never ships: it reads
/// the source folder this copy was built from with `git`, and the stats password from the login
/// keychain.
@Observable
@MainActor
final class AdminService {
    struct Usage: Decodable, Sendable {
        var today: Int
        var week: Int
        var month: Int
        var total: Int
        var newThisWeek: Int
        var keptAWeek: Int
        var versions: [String: Int]
        var feedback: Int
    }

    struct Release: Sendable, Identifiable {
        var version: String
        var published: Date?
        var downloads: Int
        var id: String { version }
    }

    struct Repository: Sendable {
        var branch = ""
        var unpushed: [String] = []
        var uncommitted: [String] = []
        var unreleased: [String] = []
        var releaseTag = ""
        var error: String?
    }

    private(set) var usage: Usage?
    private(set) var usageError: String?
    private(set) var releases: [Release] = []
    private(set) var releasesError: String?
    private(set) var repository = Repository()
    private(set) var isLoading = false
    private(set) var loadedAt: Date?
    var hasPassword: Bool { AdminKeychain.password() != nil }

    let thisVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"

    var latestRelease: Release? { releases.first }

    /// The version the most copies active in the last 30 days are on.
    var mostCommonVersion: (version: String, copies: Int)? {
        usage?.versions.max { $0.value == $1.value ? $0.key.compare($1.key, options: .numeric) == .orderedAscending : $0.value < $1.value }
            .map { ($0.key, $0.value) }
    }

    /// Copies active in 30 days that are on the latest release.
    var onLatest: Int? {
        guard let usage, let latest = latestRelease else { return nil }
        return usage.versions[latest.version] ?? 0
    }

    private let server = BoundedHTTPClient(maxBytes: 256 * 1024, allowedHosts: [MiniNotchServer.host], timeout: 15)
    private let github = BoundedHTTPClient(maxBytes: 4 * 1024 * 1024, allowedHosts: ["api.github.com"], timeout: 15)

    /// The repository this copy was built from: four folders up from this file.
    static let sourceRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func savePassword(_ password: String) {
        AdminKeychain.save(password)
        load()
    }

    func forgetPassword() {
        AdminKeychain.delete()
        usage = nil
        usageError = nil
    }

    func load() {
        isLoading = true
        var remaining = 3
        let finish: @MainActor () -> Void = { [weak self] in
            remaining -= 1
            if remaining == 0 {
                self?.isLoading = false
                self?.loadedAt = Date()
            }
        }
        loadUsage(then: finish)
        loadReleases(then: finish)
        loadRepository(then: finish)
    }

    private func loadUsage(then finish: @escaping @MainActor () -> Void) {
        guard let password = AdminKeychain.password(),
              let url = URL(string: "https://\(MiniNotchServer.host)/stats?format=json") else {
            usage = nil
            usageError = "Enter the stats password to see usage."
            finish()
            return
        }
        let auth = "Basic " + Data("admin:\(password)".utf8).base64EncodedString()
        server.fetch(url, headers: ["Authorization": auth, "Accept": "application/json"]) { [weak self] data in
            let decoded = data.flatMap { try? JSONDecoder().decode(Usage.self, from: $0) }
            Task { @MainActor [weak self] in
                self?.usage = decoded
                self?.usageError = decoded == nil ? "The server did not answer, or the password is wrong." : nil
                finish()
            }
        }
    }

    private func loadReleases(then finish: @escaping @MainActor () -> Void) {
        let url = URL(string: "https://api.github.com/repos/andrefongkc-cyber/mininotch/releases?per_page=30")!
        github.fetch(url, headers: ["Accept": "application/vnd.github+json", "User-Agent": "MiniNotch-admin"]) { [weak self] data in
            let parsed = data.flatMap(Self.parseReleases)
            Task { @MainActor [weak self] in
                self?.releases = parsed ?? []
                self?.releasesError = parsed == nil ? "GitHub did not answer." : nil
                finish()
            }
        }
    }

    nonisolated private static func parseReleases(_ data: Data) -> [Release]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let dates = ISO8601DateFormatter()
        return list.compactMap { item in
            guard let tag = item["tag_name"] as? String, item["draft"] as? Bool != true else { return nil }
            let assets = item["assets"] as? [[String: Any]] ?? []
            let downloads = assets.reduce(0) { $0 + ($1["download_count"] as? Int ?? 0) }
            let published = (item["published_at"] as? String).flatMap { dates.date(from: $0) }
            return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, published: published, downloads: downloads)
        }
        .sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
    }

    private func loadRepository(then finish: @escaping @MainActor () -> Void) {
        let root = Self.sourceRoot.path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let repository = Self.readRepository(at: root)
            Task { @MainActor [weak self] in
                self?.repository = repository
                finish()
            }
        }
    }

    nonisolated private static func readRepository(at root: String) -> Repository {
        var repository = Repository()
        guard FileManager.default.fileExists(atPath: root + "/.git") else {
            repository.error = "The source folder this copy was built from is not here."
            return repository
        }
        // Refresh what GitHub has, so "not pushed" is measured against it; offline, the last fetch.
        _ = git(["fetch", "--quiet", "--tags", "origin"], in: root)
        repository.branch = git(["rev-parse", "--abbrev-ref", "HEAD"], in: root).first ?? "?"
        repository.unpushed = git(["log", "--format=%h %s", "@{upstream}..HEAD"], in: root)
        repository.uncommitted = git(["status", "--porcelain"], in: root)
        repository.releaseTag = git(["describe", "--tags", "--abbrev=0", "--match", "v*", "origin/main"], in: root).first ?? ""
        if !repository.releaseTag.isEmpty {
            repository.unreleased = git(["log", "--format=%h %s", "\(repository.releaseTag)..origin/main"], in: root)
        }
        return repository
    }

    nonisolated private static func git(_ arguments: [String], in root: String) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        // Read before waiting: a full pipe would otherwise block the child forever.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }
}

/// The stats password, in the login keychain, never in the defaults or the repository.
enum AdminKeychain {
    private static var query: [String: Any] {
        [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.minnotch.MinNotch.admin",
        kSecAttrAccount as String: "stats-password",
        ]
    }

    static func password() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ password: String) {
        let data = Data(password.utf8)
        if SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "MiniNotch stats password"
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class AdminWindowController: NSObject {
    let service = AdminService()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 560, height: 680),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "MiniNotch Admin"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: AdminView(service: service))
            window.center()
            self.window = window
        }
        service.load()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct AdminView: View {
    @Bindable var service: AdminService
    @State private var passwordEntry = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                versions
                usage
                notPublic
                downloads
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 480, minHeight: 420)
    }

    private var header: some View {
        HStack {
            Text("MiniNotch Admin").font(.title2.bold())
            Spacer()
            if service.isLoading { ProgressView().controlSize(.small) }
            if let loadedAt = service.loadedAt {
                Text(loadedAt, style: .time).font(.caption).foregroundStyle(.secondary)
            }
            Button("Refresh") { service.load() }
                .disabled(service.isLoading)
        }
    }

    // MARK: Versions

    private var versions: some View {
        section("Versions") {
            row("This copy", service.thisVersion + " (debug build)")
            row("Latest release", service.latestRelease.map { "\($0.version)\(published($0))" } ?? "…")
            if let common = service.mostCommonVersion {
                row("Most people are on", "\(common.version), \(common.copies) of \(service.usage?.month ?? 0) active copies")
            } else {
                row("Most people are on", service.usage == nil ? "needs the stats password" : "no copies counted yet")
            }
            if let onLatest = service.onLatest, let usage = service.usage, let latest = service.latestRelease {
                row("Updated to \(latest.version)", usage.month > 0
                    ? "\(onLatest) of \(usage.month) active copies (\(onLatest * 100 / usage.month)%)"
                    : "no copies counted yet")
            }
            Text("Only copies on the version that reports to the server are counted; that starts with the release after 0.8.2.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Usage

    @ViewBuilder
    private var usage: some View {
        section("People using MiniNotch") {
            if let usage = service.usage {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    tile(usage.today, "active today")
                    tile(usage.week, "active this week")
                    tile(usage.month, "active in 30 days")
                    tile(usage.newThisWeek, "new this week")
                    tile(usage.total, "copies ever seen")
                    tile(usage.keptAWeek, "kept a week or more")
                }
                if !usage.versions.isEmpty {
                    ForEach(usage.versions.sorted { $0.key.compare($1.key, options: .numeric) == .orderedDescending }, id: \.key) { version, copies in
                        row(version, "\(copies) \(copies == 1 ? "copy" : "copies")")
                    }
                }
                row("Feedback messages", "\(usage.feedback)")
                HStack {
                    Link("Open the stats page", destination: URL(string: "https://\(MiniNotchServer.host)/stats")!)
                    Spacer()
                    Button("Forget Password") { service.forgetPassword() }
                        .buttonStyle(.link)
                }
                .font(.caption)
            } else {
                if let error = service.usageError {
                    Text(error).foregroundStyle(.secondary)
                }
                HStack {
                    SecureField("Stats password", text: $passwordEntry)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(savePassword)
                    Button("Save", action: savePassword)
                        .disabled(passwordEntry.isEmpty)
                }
                Text("Kept in this Mac's login keychain. The same password as mininotch.vercel.app/stats.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func savePassword() {
        guard !passwordEntry.isEmpty else { return }
        service.savePassword(passwordEntry)
        passwordEntry = ""
    }

    // MARK: Not public

    private var notPublic: some View {
        let repository = service.repository
        return section("Not public yet") {
            if let error = repository.error {
                Text(error).foregroundStyle(.secondary)
            } else {
                list("Changed but not committed", repository.uncommitted, empty: "Nothing: every change is committed.")
                list("Committed but not pushed to GitHub", repository.unpushed, empty: "Nothing: GitHub has every commit.")
                list("On GitHub but not in a release yet (since \(repository.releaseTag.isEmpty ? "the last release" : repository.releaseTag))",
                     repository.unreleased, empty: "Nothing: the latest release has everything on main.")
                Text("Kept on this Mac only, never in the repository: the Study notes in Application Support.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Downloads

    private var downloads: some View {
        section("Downloads from GitHub") {
            if let error = service.releasesError {
                Text(error).foregroundStyle(.secondary)
            }
            ForEach(service.releases.prefix(8)) { release in
                row(release.version + published(release), "\(release.downloads)")
            }
            Text("Each automatic update downloads the new DMG too, so the latest release's count is roughly how many copies have taken it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Pieces

    private func published(_ release: AdminService.Release) -> String {
        guard let date = release.published else { return "" }
        return ", " + date.formatted(date: .abbreviated, time: .omitted)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 16)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private func tile(_ number: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(number)").font(.title.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private func list(_ title: String, _ lines: [String], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title): \(lines.count)").fontWeight(.medium)
            if lines.isEmpty {
                Text(empty).font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(Array(lines.prefix(12).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
                if lines.count > 12 {
                    Text("and \(lines.count - 12) more").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}
#endif
