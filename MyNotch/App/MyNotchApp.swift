import SwiftUI

@main
struct MyNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("MyNotch", systemImage: "rectangle.topthird.inset.filled") {
            MenuBarContent()
        }
    }
}

private struct MenuBarContent: View {
    private let manager = NotchWindowManager.shared
    private let pomodoro = PomodoroTimer.shared
    private let claude = ClaudeUsageService.shared

    var body: some View {
        Button("Open Notch") { manager.viewModel.open(tab: .nook) }
            .disabled(manager.viewModel.isHidden)
        Button("Open Pomodoro") { manager.viewModel.open(tab: .pomodoro) }
            .disabled(manager.viewModel.isHidden)
        Button("Open Tray") { manager.viewModel.open(tab: .tray) }
            .disabled(manager.viewModel.isHidden)
        Button(manager.viewModel.isHidden ? "Show Notch" : "Hide Notch") {
            manager.setHidden(!manager.viewModel.isHidden)
        }
        Divider()
        Text("Pomodoro · \(pomodoro.phase.title) \(pomodoro.remainingText)")
        Button(pomodoro.isRunning ? "Pause Pomodoro" : (pomodoro.isActive ? "Resume Pomodoro" : "Start Pomodoro")) {
            pomodoro.toggle()
        }
        if pomodoro.isActive {
            Button("Skip Phase") { pomodoro.skip() }
            Button("Reset Pomodoro") { pomodoro.reset() }
        }
        if let usage = claude.usage, usage.session != nil || usage.week != nil {
            Divider()
            Text(claudeSummary(usage))
        }
        Divider()
        Button("Settings…") { SettingsWindowController.shared.show() }
            .keyboardShortcut(",")
        Button("Quit MyNotch") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// "Claude · Session 23% · Week 41%"
    private func claudeSummary(_ usage: ClaudeUsage) -> String {
        let now = Date()
        var parts = ["Claude"]
        if let session = usage.session { parts.append("Session \(Int(session.percent(at: now).rounded()))%") }
        if let week = usage.week { parts.append("Week \(Int(week.percent(at: now).rounded()))%") }
        return parts.joined(separator: " · ")
    }
}
