import Foundation

/// Only intervals and counters for the most recent selection. No source,
/// channel, title, stream address, credentials or raw player errors.
public struct PlaybackTiming: Sendable {
    public enum Stage: Sendable { case playerShown, addressReady, itemReady, playing, firstFrame }
    private let selection: ContinuousClock.Instant
    public private(set) var presentationMilliseconds: Int?
    public private(set) var addressMilliseconds: Int?
    public private(set) var readyMilliseconds: Int?
    public private(set) var playingMilliseconds: Int?
    public private(set) var frameMilliseconds: Int?
    public private(set) var stalls = 0
    public private(set) var reconnects = 0
    public let live: Bool
    public init(live: Bool, at instant: ContinuousClock.Instant = .now) {
        self.live = live
        selection = instant
    }

    public mutating func mark(_ stage: Stage, at instant: ContinuousClock.Instant = .now) {
        let elapsed = (instant - selection).components
        let ms = max(0, Int(elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000))
        switch stage {
        case .playerShown: if presentationMilliseconds == nil { presentationMilliseconds = ms }
        case .addressReady: if addressMilliseconds == nil { addressMilliseconds = ms }
        case .itemReady: if readyMilliseconds == nil { readyMilliseconds = ms }
        case .playing: if playingMilliseconds == nil { playingMilliseconds = ms }
        case .firstFrame: if frameMilliseconds == nil { frameMilliseconds = ms }
        }
    }
    public mutating func stalled() { stalls += 1 }
    public mutating func reconnected() { reconnects += 1 }
}

/// Reconnecting always targets the selected address. Only the person watching
/// can switch the player to a different feed.
public enum PlaybackRecovery {
    public static let stallSeconds = 15
    public static func startupSeconds(live: Bool, engine: Bool) -> Int { live ? 20 : engine ? 90 : 30 }
    public static func retryDelay(for failure: PlaybackFailure, attempts: Int, live: Bool, network: Bool) -> Int? {
        guard failure.shouldRetry, (0..<3).contains(attempts),
              live || network || failure.httpStatus != nil else { return nil }
        return (attempts + 1) * 2
    }
}
