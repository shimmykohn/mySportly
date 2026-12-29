#if os(macOS)
import AVKit
import SwiftUI

/// Keep AVKit in charge of transport, audio/subtitle menus, full screen and PiP.
/// Both AVKit and the timing observer follow the engine's active AVPlayer.
struct NativePlayerView: NSViewRepresentable {
    let player: AVPlayer
    var controls = true
    var pictureInPicture = true
    var onDisplayChange: ((Bool, AVPlayerItem?) -> Void)?
    var onPictureInPicture: ((Bool) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.videoGravity = .resizeAspect
        view.updatesNowPlayingInfoCenter = false
        view.allowsVideoFrameAnalysis = false
        view.pictureInPictureDelegate = context.coordinator
        updateNSView(view, context: context)
        context.coordinator.observation = view.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak coordinator = context.coordinator] view, _ in
            Task { @MainActor [weak view, weak coordinator] in
                guard let view else { return }
                coordinator?.onDisplayChange?(view.isReadyForDisplay, view.player?.currentItem)
            }
        }
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        context.coordinator.onDisplayChange = onDisplayChange
        context.coordinator.onPictureInPicture = onPictureInPicture
        if view.player !== player { view.player = player }
        let style: AVPlayerViewControlsStyle = controls ? .floating : .none
        if view.controlsStyle != style { view.controlsStyle = style }
        if view.showsFullScreenToggleButton != controls { view.showsFullScreenToggleButton = controls }
        if view.allowsPictureInPicturePlayback != pictureInPicture { view.allowsPictureInPicturePlayback = pictureInPicture }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AVPlayerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 480, height: 270))
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.observation = nil
        coordinator.onDisplayChange = nil
        coordinator.onPictureInPicture = nil
        view.pictureInPictureDelegate = nil
        // AVKit recomputes the window's keyboard focus chain synchronously
        // when its player is cleared. Let SwiftUI finish removing this view
        // before that traversal can touch the outgoing layout.
        DispatchQueue.main.async { view.player = nil }
    }

    @MainActor final class Coordinator: NSObject, AVPlayerViewPictureInPictureDelegate {
        var observation: NSKeyValueObservation?
        var onDisplayChange: ((Bool, AVPlayerItem?) -> Void)?
        var onPictureInPicture: ((Bool) -> Void)?

        func playerViewWillStartPicture(inPicture playerView: AVPlayerView) { onPictureInPicture?(true) }
        func playerViewDidStopPicture(inPicture playerView: AVPlayerView) { onPictureInPicture?(false) }
        func playerView(_ playerView: AVPlayerView, failedToStartPictureInPictureWithError error: Error) { onPictureInPicture?(false) }
        func playerViewShouldAutomaticallyDismissAtPicture(inPictureStart playerView: AVPlayerView) -> Bool { false }
    }
}

/// The mini player uses the same decoder, without a second set of controls.
struct VideoLayerView: NSViewRepresentable {
    let player: AVPlayer
    let onDisplayChange: (Bool, AVPlayerItem?) -> Void

    func makeCoordinator() -> NativePlayerView.Coordinator { NativePlayerView.Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        context.coordinator.onDisplayChange = onDisplayChange
        context.coordinator.observation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak view, weak coordinator = context.coordinator] _, _ in
            Task { @MainActor [weak view, weak coordinator] in
                guard let layer = view?.layer as? AVPlayerLayer else { return }
                coordinator?.onDisplayChange?(layer.isReadyForDisplay, layer.player?.currentItem)
            }
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.onDisplayChange = onDisplayChange
        if let layer = view.layer as? AVPlayerLayer, layer.player !== player { layer.player = player }
    }

    static func dismantleNSView(_ view: NSView, coordinator: NativePlayerView.Coordinator) {
        coordinator.observation = nil
        coordinator.onDisplayChange = nil
        (view.layer as? AVPlayerLayer)?.player = nil
    }
}
#endif
