import Testing
@testable import VoicePill
@Test func inputHealthTransitions() {
    var monitor = InputHealthMonitor()
    #expect(monitor.status(now: 2, started: 0) == "Нет сигнала")
    monitor.receive(rms: 0, peak: 0, clipped: 0, count: 48000, now: 3)
    #expect(monitor.status(now: 3, started: 0) == nil)
    monitor.receive(rms: 0.001, peak: 0.003, clipped: 0, count: 48000, now: 4)
    #expect(monitor.warning == "Очень тихо")
    monitor.receive(rms: 0.1, peak: 1, clipped: 1, count: 16000, now: 5)
    #expect(monitor.warning == nil)
    monitor.receive(rms: 0.7, peak: 1, clipped: 600, count: 16000, now: 6)
    #expect(monitor.warning == "Перегрузка")
    monitor.receive(rms: 0.1, peak: 0.5, clipped: 0, count: 1600, now: 7)
    #expect(monitor.warning == nil)
}
