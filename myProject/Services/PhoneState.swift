#if DEBUG
import UIKit

/// Журнал отладочной сборки: в каком состоянии телефон — энергосбережение, нагрев, зарядка. От этого скорость голоса
/// меняется в 1,5–2 раза: 2026-12-13 запись шла на ×0,21 вместо обычных ×0,13 — медленнее был весь телефон,
/// а в журнале не было видно почему
enum PhoneState {
    /// «обычный» или «энергосбережение, тёплый, на зарядке 80%»
    static var summary: String {
        var parts: [String] = []
        if ProcessInfo.processInfo.isLowPowerModeEnabled { parts.append("энергосбережение") }
        switch ProcessInfo.processInfo.thermalState {
        case .fair: parts.append("тёплый")
        case .serious: parts.append("горячий")
        case .critical: parts.append("перегрет")
        default: break
        }
        let device = UIDevice.current
        if device.isBatteryMonitoringEnabled, device.batteryState == .charging || device.batteryState == .full {
            parts.append("на зарядке \(Int((device.batteryLevel * 100).rounded()))%")
        }
        return parts.isEmpty ? "обычный" : parts.joined(separator: ", ")
    }

    private static var observers: [NSObjectProtocol] = []

    /// Один раз за запуск: состояние сейчас и каждая его смена — отдельной строкой в debug.log
    static func startLogging() {
        guard observers.isEmpty else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        DeviceLog.write("Телефон: \(summary)")
        let names = [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
                     UIDevice.batteryStateDidChangeNotification]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { DeviceLog.write("Телефон: \(summary)") }
            }
        }
    }
}
#endif
