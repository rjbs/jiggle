import AVKit
import JiggleKit
import SwiftUI

/// The video the viewer is playing, from the tap on its play mark until it
/// ends or is left.  It's streamed from the server, and not kept.
@MainActor @Observable
final class VideoPlayback {
  /// The video, by its photo's id, if one is playing or about to.
  private(set) var photoId: String?
  /// Its player, once the server has said where to play it from.
  private(set) var player: AVPlayer?
  /// The last video asked for, by its photo's id, if it couldn't be played.
  private(set) var failedId: String?
  /// Whether an external display is showing what the viewer does.  If so,
  /// the video is drawn there from here, so the system isn't to hand it over
  /// to be played there on its own.
  @ObservationIgnored var presenting = false {
    didSet { player?.allowsExternalPlayback = !presenting }
  }

  @ObservationIgnored private var tasks: [Task<Void, Never>] = []

  func play(_ photo: Photo, from library: Library) {
    stop()
    guard let video = photo.video else { return }
    photoId = photo.id
    tasks = [Task {
      do {
        let url = try await library.streamURL(for: video, contentType: "video/mp4")
        if Task.isCancelled { return }
        start(url)
      } catch {
        if !Task.isCancelled { fail() }
      }
    }]
  }

  private func start(_ url: URL) {
    #if os(iOS)
    // Heard even with the iPhone silenced, as a video that's been asked for
    // should be.
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    #endif
    let item = AVPlayerItem(url: url)
    let player = AVPlayer(playerItem: item)
    player.allowsExternalPlayback = !presenting
    self.player = player
    tasks.append(Task { [weak self] in
      for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: item).map({ _ in () }) {
        self?.stop()
      }
    })
    tasks.append(Task { [weak self] in
      while !Task.isCancelled, item.status == .unknown { try? await Task.sleep(for: .milliseconds(100)) }
      if !Task.isCancelled, item.status == .failed { self?.fail() }
    })
    player.play()
  }

  private func fail() {
    let id = photoId
    stop()
    failedId = id
  }

  func stop() {
    tasks.forEach { $0.cancel() }
    tasks = []
    let wasPlaying = player != nil
    player?.pause()
    player = nil
    photoId = nil
    failedId = nil
    #if os(iOS)
    // Lets whatever was playing before go on.
    if wasPlaying {
      Task.detached { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
    #endif
  }
}

#if os(iOS)
/// A video, with the system's controls.
struct SystemPlayer: UIViewControllerRepresentable {
  let player: AVPlayer

  func makeUIViewController(context: Context) -> AVPlayerViewController {
    let controller = AVPlayerViewController()
    controller.view.backgroundColor = .clear
    controller.player = player
    // It would outlive the viewer that has it.
    controller.allowsPictureInPicturePlayback = false
    return controller
  }

  func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
    if controller.player != player { controller.player = player }
  }
}
#else
/// A video, with the system's controls: the ones that float, to leave the
/// corners to the viewer's.
struct SystemPlayer: NSViewRepresentable {
  let player: AVPlayer

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .floating
    view.player = player
    return view
  }

  func updateNSView(_ view: AVPlayerView, context: Context) {
    if view.player != player { view.player = player }
  }
}
#endif
