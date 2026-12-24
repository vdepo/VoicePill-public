import SwiftUI
import Foundation

struct InputHealthMonitor {
    private var lastBuffer: Double?
    private var quiet = 0, loud = 0
    private(set) var warning: String?
    mutating func receive(rms: Float, peak: Float, clipped: Int, count: Int, now: Double) {
        lastBuffer = now
        quiet = rms > 0.00015 && rms < 0.0025 ? quiet + count : 0
        loud = peak >= 0.99 && clipped * 100 >= count ? loud + count : 0
        warning = loud >= 4800 ? "Перегрузка" : quiet >= 40000 ? "Очень тихо" : nil
    }
    func status(now: Double, started: Double) -> String? {
        now - (lastBuffer ?? started) > 1.5 ? "Нет сигнала" : warning
    }
}

@MainActor
extension OverlayMeterModel {
    func watchInput(_ recorder: AudioRecorder) {
        healthTask?.cancel()
        healthTask = Task { [weak self, weak recorder] in
            let start = AudioRecorder.monotonicSeconds()
            var previous: UInt32?
            var showUntil = start
            var name: String?
            var changed = false
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled, let self, let recorder else { return }
                let now = AudioRecorder.monotonicSeconds()
                let (device, warning) = recorder.healthSnapshot(now: now, started: start)
                if device != previous {
                    changed = previous != nil && device != nil
                    previous = device
                    name = device.flatMap { AudioRecorder.deviceName(for: $0) }
                    showUntil = now + 1.3
                }
                let message = warning ?? (now < showUntil ? name : nil)
                let alert: OverlayEvent?
                switch warning {
                case "Нет сигнала": alert = .noSignal
                case "Перегрузка": alert = .overload
                case "Очень тихо": alert = .quiet
                default: alert = changed && now < showUntil ? .deviceChanged : nil
                }
                if self.inputAlert != alert {
                    self.inputAlert = alert
                    if let alert, self.notifications.settings.allows(alert), alert.priority >= 2 {
                        announceInput(alert)
                    }
                }
                if self.inputNotice != message { self.inputNotice = message }
            }
        }
    }
}

@MainActor private func announceInput(_ event: OverlayEvent) {
    AccessibilityNotification.Announcement(event.presentation.label).post()
}
