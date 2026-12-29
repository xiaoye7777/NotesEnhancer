import Foundation

// One pending wake-up at most. The next user event can bring a slow check forward.
final class RefreshScheduler {
    private var timer: Timer?
    var refresh: (() -> Void)?

    func schedule(after delay: TimeInterval) {
        let next = Date(timeIntervalSinceNow: delay)
        if let timer, timer.isValid, timer.fireDate <= next { return }
        cancel()
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            self?.timer = nil
            self?.refresh?()
        }
        timer.tolerance = min(0.2, delay * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }

    deinit { cancel() }
}
