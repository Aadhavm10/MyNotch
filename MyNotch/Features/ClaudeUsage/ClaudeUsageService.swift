import Foundation
import Observation

/// One rolling usage limit: how much of it is used (0–100%) and when it starts over.
struct ClaudeUsageLimit: Equatable {
    var percent: Double
    /// Nil while nothing has been used in this window yet.
    var resetsAt: Date?

    /// Usage at `now`: once the reset time has passed the window has started over at 0%,
    /// even if the numbers were fetched before that.
    func percent(at now: Date) -> Double {
        if let resetsAt, resetsAt <= now { return 0 }
        return min(max(percent, 0), 100)
    }

    /// How far through the window `now` is (0–1), for the even-pace marker; nil when unknown.
    func elapsed(at now: Date, windowLength: TimeInterval) -> Double? {
        guard let resetsAt, resetsAt > now else { return nil }
        return min(max(1 - resetsAt.timeIntervalSince(now) / windowLength, 0), 1)
    }
}

/// The plan limits Claude Code's `/usage` shows.
struct ClaudeUsage: Equatable {
    var session: ClaudeUsageLimit? // five_hour
    var week: ClaudeUsageLimit? // seven_day, all models
    var weekOpus: ClaudeUsageLimit? // seven_day_opus
    var weekSonnet: ClaudeUsageLimit? // seven_day_sonnet

    static let sessionLength: TimeInterval = 5 * 3600
    static let weekLength: TimeInterval = 7 * 86400
}

enum ClaudeUsageProblem: Error, Equatable {
    /// No Claude Code sign-in on this Mac (or it signed in with an API key, which has no plan limits).
    case notSignedIn
    /// The saved token ran out or was rejected. Claude Code renews it the next time it runs.
    case signInExpired
    case failed(String)
}

/// Reads your Claude plan usage (current 5-hour session and week) with Claude Code's sign-in.
/// The token is only read, kept in memory, and sent to api.anthropic.com; MyNotch never renews
/// or rewrites it, so it can't sign Claude Code out.
@Observable
final class ClaudeUsageService {
    static let shared = ClaudeUsageService()

    private(set) var usage: ClaudeUsage?
    private(set) var plan: String?
    private(set) var problem: ClaudeUsageProblem?
    private(set) var isRefreshing = false
    private(set) var lastUpdated: Date?

    @ObservationIgnored private var credentials: ClaudeCredentials?
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var pollTimer: Timer?

    /// The endpoint behind Claude Code's `/usage`. It isn't a documented public API, so it may change.
    private static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    private init() {
        // Keeps the numbers current for the next hover, while the widget is in the Nook.
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            guard let self, isWidgetEnabled else { return }
            refresh()
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private var isWidgetEnabled: Bool { SettingsStore.shared.widgets.enabled.contains(.claudeUsage) }

    func start() {
        if isWidgetEnabled { refresh() }
    }

    /// When the widget appears: skips the request if the last one was moments ago.
    func refreshIfStale() {
        let maxAge: TimeInterval = problem == nil ? 60 : 20
        if let lastAttempt, Date().timeIntervalSince(lastAttempt) < maxAge { return }
        refresh()
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastAttempt = Date()
        let cached = credentials
        DispatchQueue.global(qos: .utility).async {
            // Claude Code renews its token as it runs, so read the saved one again once ours runs out.
            if let cached, !cached.isExpired {
                self.fetch(with: cached, canRetry: true)
            } else {
                self.fetch(with: ClaudeCredentials.load(), canRetry: false)
            }
        }
    }

    /// `canRetry`: the token came from memory, so if it's rejected, the saved one may be newer.
    private func fetch(with credentials: ClaudeCredentials?, canRetry: Bool) {
        guard let credentials else { return finish(.failure(.notSignedIn), credentials: nil) }
        guard !credentials.isExpired else { return finish(.failure(.signInExpired), credentials: nil) }

        var request = URLRequest(url: Self.endpoint, timeoutInterval: 15)
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 || status == 403 {
                if canRetry, let saved = ClaudeCredentials.load(), saved.accessToken != credentials.accessToken {
                    return self.fetch(with: saved, canRetry: false)
                }
                // 403: the sign-in works but can't read usage (e.g. a token made for inference only).
                let problem: ClaudeUsageProblem = status == 401
                    ? .signInExpired
                    : .failed("This Claude Code sign-in can't read usage")
                return self.finish(.failure(problem), credentials: nil)
            }
            if let error {
                return self.finish(.failure(.failed(error.localizedDescription)), credentials: credentials)
            }
            guard status == 200, let data, let usage = ClaudeUsage(json: data) else {
                let message = status == 429 ? "Too many requests; try again soon" : "Unexpected response (\(status))"
                return self.finish(.failure(.failed(message)), credentials: credentials)
            }
            self.finish(.success(usage), credentials: credentials)
        }.resume()
    }

    private func finish(_ result: Result<ClaudeUsage, ClaudeUsageProblem>, credentials: ClaudeCredentials?) {
        DispatchQueue.main.async {
            self.isRefreshing = false
            self.credentials = credentials
            if let credentials { self.plan = credentials.planName }
            switch result {
            case let .success(usage):
                self.usage = usage
                self.lastUpdated = Date()
                self.problem = nil
            case let .failure(problem):
                self.problem = problem
                // Older numbers stay up (dimmed) through a hiccup, but not once signed out.
                if problem == .notSignedIn {
                    self.usage = nil
                    self.plan = nil
                }
            }
        }
    }
}

extension ClaudeUsage {
    /// Parses the usage response leniently: any limit can be missing or null.
    init?(json data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func limit(_ key: String) -> ClaudeUsageLimit? {
            guard let entry = root[key] as? [String: Any],
                  let percent = (entry["utilization"] as? NSNumber)?.doubleValue
            else { return nil }
            let resetsAt = (entry["resets_at"] as? String).flatMap(ClaudeUsage.date(from:))
            return ClaudeUsageLimit(percent: percent, resetsAt: resetsAt)
        }
        self.init(
            session: limit("five_hour"),
            week: limit("seven_day"),
            weekOpus: limit("seven_day_opus"),
            weekSonnet: limit("seven_day_sonnet")
        )
    }

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainFormatter = ISO8601DateFormatter()

    /// e.g. "2026-11-21T19:00:00.123456+00:00". Falls back to dropping the fraction, which may have
    /// more digits than the formatter accepts.
    private static func date(from string: String) -> Date? {
        if let date = fractionalFormatter.date(from: string) { return date }
        let trimmed = string.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return plainFormatter.date(from: trimmed)
    }
}

/// Claude Code's saved sign-in: in the login keychain on macOS, or in ~/.claude/.credentials.json.
struct ClaudeCredentials: Equatable {
    var accessToken: String
    var expiresAt: Date?
    var subscriptionType: String?
    var rateLimitTier: String?

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt <= Date().addingTimeInterval(30)
    }

    /// "Pro", "Max 20x"…
    var planName: String? {
        guard let type = subscriptionType, !type.isEmpty else { return nil }
        var name = type.prefix(1).uppercased() + String(type.dropFirst())
        if let tier = rateLimitTier, let range = tier.range(of: #"\d+x$"#, options: .regularExpression) {
            name += " " + String(tier[range])
        }
        return name
    }

    /// Runs `security` and reads a file, so call it off the main thread.
    static func load() -> ClaudeCredentials? {
        keychainItem().flatMap(parse) ?? credentialsFile().flatMap(parse)
    }

    /// Read through `security`, the tool Claude Code saves the item with, so the item's access list
    /// normally already allows it and macOS doesn't ask. If it does ask, "Always Allow" sticks.
    private static func keychainItem() -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    private static func credentialsFile() -> Data? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/.credentials.json")
        return try? Data(contentsOf: url)
    }

    private static func parse(_ data: Data) -> ClaudeCredentials? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty
        else { return nil }
        let expiresAt = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return ClaudeCredentials(
            accessToken: token,
            expiresAt: expiresAt,
            subscriptionType: oauth["subscriptionType"] as? String,
            rateLimitTier: oauth["rateLimitTier"] as? String
        )
    }
}
