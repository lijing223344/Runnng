import AVFoundation
import Combine

/// The OS owns the output route. Losing it changes only the sound path,
/// never the athlete's clock or an explicit pause.
enum TrainingAudioSession {
    enum Event {
        case lost, ended, route, servicesLost, reset
#if os(watchOS)
        case wake
#endif
    }

    static var events: AnyPublisher<Event, Never> {
        let center = NotificationCenter.default
        let calls = center.publisher(for: AVAudioSession.interruptionNotification)
            .compactMap { note -> Event? in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
                return type == .began ? .lost : .ended
            }
        let routes = center.publisher(for: AVAudioSession.routeChangeNotification)
            .compactMap { note -> Event? in
                guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return nil }
                switch reason {
                case .oldDeviceUnavailable, .newDeviceAvailable, .noSuitableRouteForCategory: return .route
#if os(watchOS)
                case .wakeFromSleep, .routeConfigurationChange: return .wake
#endif
                default: return nil
                }
            }
        return Publishers.Merge4(calls, routes,
            center.publisher(for: AVAudioSession.mediaServicesWereLostNotification).map { _ in Event.servicesLost },
            center.publisher(for: AVAudioSession.mediaServicesWereResetNotification).map { _ in Event.reset })
            .receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    nonisolated static func configure(training: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || !session.categoryOptions.contains(.mixWithOthers) {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        // Unsupported preferences must not prevent playback. Full-screen calls
        // and accepted calls can interrupt even when this succeeds.
        try? session.setPrefersNoInterruptionsFromSystemAlerts(training)
#if os(iOS)
        // Starting the phone's output engine activates its session. Avoid a
        // separate blocking activation on the main thread on iOS 27 and later.
        if #available(iOS 27, *) { return }
#endif
        try session.setActive(true)
    }

#if os(watchOS)
    nonisolated static func cancelPriming() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
#endif

    nonisolated static func endTraining() {
        try? AVAudioSession.sharedInstance().setPrefersNoInterruptionsFromSystemAlerts(false)
    }
}
