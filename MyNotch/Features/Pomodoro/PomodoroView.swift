import SwiftUI

struct PomodoroRing: View {
    let progress: Double
    let color: Color
    var lineWidth: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: progress)
        }
    }
}

/// The Pomodoro tab: the timer, its controls and phase picker on the left; today's goal and the
/// last 7 days on the right.
struct PomodoroView: View {
    let timer: PomodoroTimer
    private var settings: PomodoroSettings { SettingsStore.shared.pomodoro }

    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(.white.opacity(0.03))
            .overlay {
                HStack(spacing: 14) {
                    ring
                    VStack(alignment: .leading, spacing: 10) {
                        status
                        controls
                        phasePicker
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Divider().overlay(.white.opacity(0.12))
                    stats.frame(width: 156)
                }
                .padding(10)
            }
    }

    /// As tall as the tab allows; the text scales with it.
    private var ring: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                PomodoroRing(progress: timer.progress, color: timer.phase.color, lineWidth: max(4, size * 0.055))
                VStack(spacing: 1) {
                    Text(timer.remainingText)
                        .font(.system(size: size * 0.21, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                    Text(timer.phase.title)
                        .font(.system(size: max(8, size * 0.085), weight: .semibold))
                        .foregroundStyle(timer.phase.color)
                        .textCase(.uppercase)
                }
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var status: some View {
        HStack(spacing: 6) {
            Image(systemName: timer.phase.symbol)
                .foregroundStyle(timer.phase.color)
            Text(statusText)
                .foregroundStyle(.white.opacity(0.7))
        }
        .font(.system(size: 11, weight: .semibold))
        .lineLimit(1)
    }

    private var statusText: String {
        let rounds = max(1, settings.roundsBeforeLongBreak)
        switch timer.phase {
        case .work:
            let round = "Round \(min(timer.roundInCycle + 1, rounds)) of \(rounds)"
            return timer.isActive ? round : "Ready to focus · \(round.lowercased())"
        case .shortBreak, .longBreak:
            return "Next: focus for \(Int(settings.workMinutes)) min"
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            CircleButton(symbol: timer.isRunning ? "pause.fill" : "play.fill", prominent: true) { timer.toggle() }
                .help(timer.isRunning ? "Pause" : (timer.isActive ? "Resume" : "Start"))
            CircleButton(symbol: "forward.end.fill") { timer.skip() }
                .disabled(!timer.isActive)
                .help("Skip to the next phase")
            CircleButton(symbol: "arrow.counterclockwise") { timer.reset() }
                .disabled(!timer.isActive)
                .help("Reset")
        }
    }

    /// Start any phase right away, e.g. a break after focusing without the timer.
    private var phasePicker: some View {
        HStack(spacing: 4) {
            ForEach([PomodoroPhase.work, .shortBreak, .longBreak], id: \.self) { phase in
                let minutes = Int((timer.duration(of: phase) / 60).rounded())
                PhaseChip(
                    title: "\(phase.shortTitle) \(minutes)m",
                    color: phase.color,
                    isCurrent: timer.isActive && timer.phase == phase
                ) {
                    timer.start(phase: phase)
                }
                .help("Start \(phase.title.lowercased()) now (\(minutes) min)")
            }
        }
    }

    private var stats: some View {
        let goal = max(1, settings.dailyGoal)
        let done = timer.stats.todayCount
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    statLabel("Today")
                    Spacer(minLength: 4)
                    Text("\(done) of \(goal)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(done >= goal ? PomodoroPhase.shortBreak.color : .white.opacity(0.7))
                }
                goalDots(done: done, goal: goal)
            }
            .help("Focus sessions today")
            VStack(alignment: .leading, spacing: 5) {
                statLabel("Last 7 days")
                historyBars
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func statLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white.opacity(0.45))
            .textCase(.uppercase)
    }

    /// A dot per session of today's goal; a bar instead when the goal has too many dots to fit.
    private func goalDots(done: Int, goal: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 3) {
                ForEach(0 ..< goal, id: \.self) { index in
                    Circle()
                        .fill(index < done ? PomodoroPhase.work.color : .white.opacity(0.15))
                        .frame(width: 7, height: 7)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule()
                        .fill(PomodoroPhase.work.color)
                        .frame(width: geo.size.width * min(1, CGFloat(done) / CGFloat(goal)))
                }
            }
            .frame(height: 6)
        }
    }

    private var historyBars: some View {
        let history = timer.stats.history(days: 7)
        let maxCount = max(1, history.map(\.count).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 0) {
            ForEach(history, id: \.date) { entry in
                VStack(spacing: 3) {
                    Capsule()
                        .fill(Calendar.current.isDateInToday(entry.date) ? PomodoroPhase.work.color : .white.opacity(0.35))
                        .frame(width: 8, height: max(3, 26 * CGFloat(entry.count) / CGFloat(maxCount)))
                    Text(entry.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                }
                .frame(maxWidth: .infinity)
                .help("\(entry.count) on \(entry.date.formatted(date: .abbreviated, time: .omitted))")
            }
        }
        .frame(height: 40, alignment: .bottom)
    }
}

private extension PomodoroPhase {
    var shortTitle: String {
        switch self {
        case .work: "Focus"
        case .shortBreak: "Break"
        case .longBreak: "Long"
        }
    }
}

private struct PhaseChip: View {
    let title: String
    let color: Color
    let isCurrent: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(isCurrent ? color : .white.opacity(hovering ? 0.9 : 0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(isCurrent ? color.opacity(0.18) : .white.opacity(hovering ? 0.12 : 0.06)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct CircleButton: View {
    let symbol: String
    var prominent = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 28, height: 28)
                .foregroundStyle(prominent ? .black : .white)
                .background(Circle().fill(prominent ? Color.white.opacity(hovering ? 1 : 0.9) : .white.opacity(hovering ? 0.2 : 0.1)))
                .opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
