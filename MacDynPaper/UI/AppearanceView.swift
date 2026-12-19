import MacDynPaperKit
import SwiftUI

/// Automatic light/dark mode: switch, today's times and offsets (PLAN §15).
struct AppearanceView: View {
    @Environment(AppModel.self) private var model

    /// Offsets are limited to ±3 h and change in 5-minute steps.
    static let offsetRange = -180 ... 180
    static let offsetStep = 5

    var body: some View {
        let appearance = model.settings.appearance
        Toggle(isOn: binding(\.enabled)) {
            Text("Switch between light and dark mode")
            Text("Light mode from sunrise, dark mode from half an hour before sunset, computed for the current location. A change you make in between holds until the next switch.")
        }
        .onAppear { model.refreshAppearancePermission() }
        // Back from System Settings: pick up a changed permission.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshAppearancePermission()
            model.refreshSystemAppearance()
        }

        if appearance.enabled {
            let transitions = model.appearanceTransitions
            row(.light, transitions: transitions, offset: binding(\.lightOffset))
            row(.dark, transitions: transitions, offset: binding(\.darkOffset))

            LabeledContent("Next switch") {
                if let next = model.nextAppearanceSwitch {
                    Text(nextText(next))
                } else {
                    Text(verbatim: "—")
                }
            }

            if model.systemSwitchesAppearance {
                notice(Text("Appearance in System Settings is set to Auto, so macOS switches at its own times as well. Choose Light or Dark there."),
                       button: Text("Open Appearance Settings"), action: SystemAppearance.openAppearanceSettings)
            }
            if let error = model.appearanceError {
                if error.isNotPermitted {
                    notice(Text("MacDynPaper may not switch the appearance. Allow it to control System Events under Privacy & Security › Automation."),
                           button: Text("Open Privacy Settings"), action: SystemAppearance.openAutomationSettings)
                } else {
                    notice(Text("The appearance could not be switched: \(error.message) (\(error.code))"), button: nil, action: {})
                }
            }
        }
    }

    // MARK: - Rows

    private func row(_ mode: AppearanceSchedule.Mode, transitions: [AppearanceSchedule.Transition], offset: Binding<Int>) -> some View {
        let transition = transitions.first { $0.mode == mode }
        return LabeledContent {
            HStack(spacing: 6) {
                Text(Self.offsetText(offset.wrappedValue))
                    .monospacedDigit()
                    .frame(minWidth: 64, alignment: .trailing)
                Stepper(value: offset, in: Self.offsetRange, step: Self.offsetStep) { EmptyView() }
                    .labelsHidden()
                    .help(mode == .light ? Text("Earlier or later than sunrise") : Text("Earlier or later than half an hour before sunset"))
            }
        } label: {
            switch mode {
            case .light:
                Text("Light mode from \(time(transition?.date))")
                Text(verbatim: String(localized: "Sunrise today: \(time(transition?.base))") + weatherText(transition))
            case .dark:
                Text("Dark mode from \(time(transition?.date))")
                Text(verbatim: String(localized: "Sunset today: \(time(transition?.base))") + weatherText(transition))
            }
        }
    }

    /// ", weather +14 min" when the weather moves the switch (PLAN §17).
    private func weatherText(_ transition: AppearanceSchedule.Transition?) -> String {
        guard let shift = transition?.weatherShift, abs(shift) >= 60 else { return "" }
        return ", " + String(localized: "weather \(WeatherText.minutes(shift))")
    }

    private func notice(_ text: Text, button: Text?, action: @escaping () -> Void) -> some View {
        HStack {
            Label { text } icon: { Image(systemName: "exclamationmark.triangle") }
                .foregroundStyle(.orange)
            Spacer()
            if let button { Button(action: action) { button } }
        }
    }

    // MARK: - Formatting

    /// "+15 min", "−25 min", "±0 min".
    static func offsetText(_ minutes: Int) -> String {
        let sign = minutes > 0 ? "+" : minutes < 0 ? "−" : "±"
        return String(localized: "\(sign)\(abs(minutes)) min")
    }

    private func time(_ date: Date?) -> String {
        guard let date else { return "—" }
        return date.roundedToMinute.formatted(date: .omitted, time: .shortened)
    }

    private func nextText(_ next: AppearanceSchedule.Transition) -> String {
        let calendar = Calendar.current
        let time = time(next.date)
        let tomorrow = !calendar.isDate(next.date, inSameDayAs: model.now)
        switch (next.mode, tomorrow) {
        case (.light, false): return String(localized: "Light mode at \(time)")
        case (.light, true): return String(localized: "Light mode tomorrow at \(time)")
        case (.dark, false): return String(localized: "Dark mode at \(time)")
        case (.dark, true): return String(localized: "Dark mode tomorrow at \(time)")
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<AppearanceSettings, T>) -> Binding<T> {
        Binding(get: { model.settings.appearance[keyPath: keyPath] }) { value in
            var appearance = model.settings.appearance
            appearance[keyPath: keyPath] = value
            model.setAppearance(appearance)
        }
    }
}
