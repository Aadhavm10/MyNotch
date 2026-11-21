import SwiftUI

/// Claude plan usage at a glance: the current 5-hour session and the week, each as a bar with
/// when it resets. The tick on a bar is where usage would be at an even pace through the window.
struct ClaudeUsageWidget: View {
    private let service = ClaudeUsageService.shared

    static let accent = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let warning = Color(red: 1, green: 0.36, blue: 0.33)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { service.refreshIfStale() }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkle")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Self.accent)
            Text("Claude")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
            if let plan = service.plan {
                Text(plan)
                    .font(.system(size: 8, weight: .bold))
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if service.isRefreshing {
                ProgressView().controlSize(.mini)
            } else {
                RefreshButton(help: refreshHelp) { service.refresh() }
            }
        }
    }

    private var refreshHelp: String {
        guard let updated = service.lastUpdated else { return "Refresh" }
        return "Updated \(updated.formatted(date: .omitted, time: .shortened)). Click to refresh."
    }

    @ViewBuilder private var content: some View {
        if let usage = service.usage, usage.session != nil || usage.week != nil {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 6) {
                    // Drops the reset lines when the Nook is too short for them.
                    ViewThatFits(in: .vertical) {
                        rows(usage, now: context.date, showResets: true)
                        rows(usage, now: context.date, showResets: false)
                    }
                    .opacity(service.problem == nil ? 1 : 0.55)
                    if let footnote {
                        Text(footnote)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.orange.opacity(0.85))
                            .lineLimit(1)
                    }
                }
            }
        } else if service.usage != nil {
            EmptyStateView(symbol: "chart.bar", text: "No usage limits reported for this account")
        } else {
            switch service.problem {
            case .notSignedIn:
                EmptyStateView(symbol: "person.crop.circle.badge.questionmark", text: "Log in to Claude Code to see your usage")
            case .signInExpired:
                EmptyStateView(symbol: "key", text: "Sign-in expired. Run Claude Code to renew it")
            case let .failed(message):
                EmptyStateView(symbol: "exclamationmark.triangle", text: message)
            case nil:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func rows(_ usage: ClaudeUsage, now: Date, showResets: Bool) -> some View {
        VStack(alignment: .leading, spacing: showResets ? 8 : 6) {
            UsageRow(
                title: "Session", limit: usage.session, windowLength: ClaudeUsage.sessionLength,
                now: now, showReset: showResets, detail: nil
            )
            UsageRow(
                title: "Week", limit: usage.week, windowLength: ClaudeUsage.weekLength,
                now: now, showReset: showResets, detail: modelDetail(usage, now: now)
            )
        }
    }

    /// Per-model weekly limits (some plans have them), shown in the week bar's tooltip.
    private func modelDetail(_ usage: ClaudeUsage, now: Date) -> String? {
        var parts: [String] = []
        if let opus = usage.weekOpus { parts.append("Opus only: \(Int(opus.percent(at: now).rounded()))%") }
        if let sonnet = usage.weekSonnet { parts.append("Sonnet only: \(Int(sonnet.percent(at: now).rounded()))%") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var footnote: String? {
        switch service.problem {
        case .signInExpired: return "Sign-in expired · run Claude Code"
        case .failed:
            guard let updated = service.lastUpdated else { return "Couldn't refresh" }
            return "Couldn't refresh · \(updated.formatted(.relative(presentation: .named)))"
        case .notSignedIn, nil: return nil
        }
    }
}

private struct UsageRow: View {
    let title: String
    let limit: ClaudeUsageLimit?
    let windowLength: TimeInterval
    let now: Date
    let showReset: Bool
    let detail: String?

    var body: some View {
        let percent = limit?.percent(at: now)
        let pace = limit?.elapsed(at: now, windowLength: windowLength)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 4)
                Text(percent.map { "\(Int($0.rounded()))%" } ?? "–")
                    .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
            }
            UsageBar(
                fraction: (percent ?? 0) / 100,
                pace: pace,
                color: (percent ?? 0) >= 90 ? ClaudeUsageWidget.warning : ClaudeUsageWidget.accent
            )
            if showReset {
                Text(resetText)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .help(helpText(percent: percent, pace: pace))
    }

    private var resetText: String {
        guard let limit else { return "Not available" }
        guard let resetsAt = limit.resetsAt else { return "Starts with your next message" }
        let left = resetsAt.timeIntervalSince(now)
        if left <= 0 { return "Reset at \(resetsAt.formatted(date: .omitted, time: .shortened))" }
        if left < 86400 {
            let minutes = Int((left / 60).rounded(.up))
            return minutes >= 60 ? "Resets in \(minutes / 60)h \(minutes % 60)m" : "Resets in \(minutes)m"
        }
        return "Resets \(resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
    }

    private func helpText(percent: Double?, pace: Double?) -> String {
        var lines: [String] = []
        if let percent {
            lines.append("\(Int(percent.rounded()))% of this \(title.lowercased())'s limit used")
        }
        if let pace {
            lines.append("\(Int((pace * 100).rounded()))% of the \(title.lowercased()) has passed (the tick)")
        }
        if let detail { lines.append(detail) }
        return lines.joined(separator: "\n")
    }
}

private struct UsageBar: View {
    let fraction: Double
    /// Where an even pace would be, 0–1.
    let pace: Double?
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            // Overlays, so the taller pace tick doesn't change the bar's own size.
            Capsule()
                .fill(.white.opacity(0.12))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(color)
                        .frame(width: fraction > 0 ? max(geo.size.height, width * min(fraction, 1)) : 0)
                }
                .overlay(alignment: .leading) {
                    if let pace {
                        Capsule()
                            .fill(.white.opacity(0.8))
                            .frame(width: 2, height: geo.size.height + 4)
                            .offset(x: min(max(width * pace - 1, 0), width - 2))
                    }
                }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.4), value: fraction)
    }
}

private struct RefreshButton: View {
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(hovering ? 0.85 : 0.4))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}
