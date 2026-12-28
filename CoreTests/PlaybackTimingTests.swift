import Foundation
import Testing
@testable import SportlyCore

struct PlaybackTimingTests {
    @Test func firstFrameAndTransportAreMeasuredSeparatelyEvenAcrossRetries() {
        let start = ContinuousClock.now
        var timing = PlaybackTiming(live: true, at: start)
        timing.mark(.addressReady, at: start + .milliseconds(17))
        timing.mark(.playerShown, at: start + .milliseconds(129))
        timing.mark(.itemReady, at: start + .milliseconds(870))
        timing.mark(.playing, at: start + .milliseconds(1040))
        timing.mark(.firstFrame, at: start + .milliseconds(1326))
        timing.stalled()
        timing.reconnected()
        timing.mark(.playing, at: start + .seconds(22))
        timing.mark(.firstFrame, at: start + .seconds(23))
        timing.mark(.playerShown, at: start + .seconds(24))
        timing.mark(.itemReady, at: start + .seconds(25))
        #expect(timing.addressMilliseconds == 17)
        #expect(timing.presentationMilliseconds == 129)
        #expect(timing.readyMilliseconds == 870)
        #expect(timing.playingMilliseconds == 1040)
        #expect(timing.frameMilliseconds == 1326)
        #expect(timing.stalls == 1 && timing.reconnects == 1)
    }
    @Test func retriesAreBoundedAndPermanentFailuresStop() {
        let network = PlaybackFailure(httpStatus: 503)
        let waits = (0...6).compactMap { PlaybackRecovery.retryDelay(for: network, attempts: $0, live: true, network: true) }
        #expect(waits == [2, 4, 6])
        for code in [401, 403, 404, 460, 511] {
            #expect(PlaybackRecovery.retryDelay(for: .init(httpStatus: code), attempts: 0, live: true, network: true) == nil)
        }
        #expect(PlaybackRecovery.retryDelay(for: .init(httpStatus: nil), attempts: 0, live: false, network: false) == nil)
        #expect(PlaybackRecovery.retryDelay(for: .init(httpStatus: nil), attempts: 0, live: false, network: true) == 2)
        #expect(PlaybackRecovery.startupSeconds(live: true, engine: false) == 20)
        #expect(PlaybackRecovery.startupSeconds(live: false, engine: true) > PlaybackRecovery.startupSeconds(live: false, engine: false))
    }
}
