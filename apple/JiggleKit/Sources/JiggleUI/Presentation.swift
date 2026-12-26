#if os(iOS)
import AVFoundation
import JiggleKit
import SwiftUI
import UIKit

/// The photo the viewer is on, for a TV or another external display: as
/// large as it fits, on black, and nothing else.  It follows the viewer on
/// the device, and can't be touched.
///
/// This is drawn in a scene of its own, so what it follows is an object
/// that both scenes have.
struct Presentation: View {
  let library: Library
  let motion: ViewerMotion
  /// What's drawn, which is the last photo until the next one is here, so
  /// that the screen doesn't go black between them.
  @State private var shown: Shown?
  @Environment(\.displayScale) private var scale

  private struct Shown {
    var id: String
    var image: CGImage
  }

  var body: some View {
    GeometryReader { geometry in
      let maxPixels = Int((max(geometry.size.width, geometry.size.height) * scale).rounded(.up))
      ZStack {
        Color.black
        if let shown {
          Image(decorative: shown.image, scale: 1)
            .resizable()
            .scaledToFit()
            .frame(width: geometry.size.width, height: geometry.size.height)
            // A better image of the same photo just takes its place.
            .id(shown.id)
            .transition(.opacity)
        }
        if let player = motion.playback.player {
          PlayerScreen(player: player)
        }
      }
      .task(id: "\(motion.photo?.id ?? "")@\(maxPixels)") { await load(maxPixels: maxPixels) }
    }
    .ignoresSafeArea()
    .statusBarHidden()
  }

  /// Shows the photo's grid image, which is here already, then its largest.
  private func load(maxPixels: Int) async {
    guard maxPixels > 0, let photo = motion.photo else { return }
    let large = photo.largestImage
    for rendition in [photo.renditions[Thumbnails.rendition], large].compactMap(\.self) {
      let fits = min(maxPixels, max(rendition.width, rendition.height))
      // If the large one is ready, the small one would only be a flicker.
      if rendition != large, let large, library.images.cached(large, maxPixels: min(maxPixels, max(large.width, large.height))) != nil { continue }
      guard let image = await library.images.image(rendition, maxPixels: fits) else { continue }
      if Task.isCancelled { return }
      withAnimation(shown?.id == photo.id ? nil : .easeInOut(duration: 0.3)) {
        shown = Shown(id: photo.id, image: image)
      }
    }
  }
}

/// A video with no controls, drawn by a player that's controlled elsewhere.
private struct PlayerScreen: UIViewRepresentable {
  let player: AVPlayer

  final class Screen: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
  }

  func makeUIView(context: Context) -> Screen { Screen() }

  func updateUIView(_ screen: Screen, context: Context) {
    if screen.playerLayer.player != player { screen.playerLayer.player = player }
  }
}

extension View {
  /// Puts the viewer's photo on an external display, while there is one and
  /// this view is on the screen.  Otherwise the display mirrors the device,
  /// as it would for any app.
  func presentsExternally(library: Library, motion: ViewerMotion) -> some View {
    sceneAccessory {
      ExternalNonInteractiveAccessory {
        Presentation(library: library, motion: motion)
      }
      .onAvailabilityChange { motion.presenting = $0 }
    }
    // Whoever is watching the TV isn't touching the phone, and if the phone
    // slept, the photo would go.
    .onChange(of: motion.presenting) { _, presenting in
      UIApplication.shared.isIdleTimerDisabled = presenting
      motion.playback.presenting = presenting
    }
    .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
  }
}
#endif
