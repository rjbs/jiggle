import JiggleKit
import SwiftUI

/// The stack one photo at a time, filling the screen, in the grid's order:
/// a swipe, or an arrow key, moves to the next or the one before.  On
/// iOS, a pinch or a double tap zooms into a photo.
///
/// Each photo is shown first from its grid image, which is kept on the
/// device, and then from its largest rendition once that's here, and the
/// neighbors' are fetched ahead so a swipe needn't wait.
struct Viewer: View {
  let library: Library
  let photos: [Photo]
  /// The photo showing, by id: set to open the viewer at a photo, and
  /// changed by the viewer as it moves.
  @Binding var current: String?
  let close: () -> Void

  @FocusState private var focused: Bool

  /// The rendition the viewer draws, the largest made for the site.
  static let rendition = "2048.webp"

  /// The best rendition there is of a photo for the whole screen.
  static func large(_ photo: Photo) -> Rendition? {
    photo.renditions[rendition] ?? photo.renditions["1024.webp"] ?? photo.renditions[Thumbnails.rendition]
  }

  var body: some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(photos) { photo in
          Page(library: library, photo: photo, isCurrent: photo.id == current)
            .containerRelativeFrame([.horizontal, .vertical])
        }
      }
      .scrollTargetLayout()
    }
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: $current)
    .scrollIndicators(.hidden)
    .background(.black)
    .ignoresSafeArea()
    .overlay(alignment: .topLeading) {
      Button("Close", systemImage: "xmark", action: close)
        .labelStyle(.iconOnly)
        .font(.title2)
        .foregroundStyle(.white)
        .padding(12)
        .background(.black.opacity(0.4), in: Circle())
        .padding()
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityIdentifier("viewer.close")
        // Which photo is showing, for the UI tests to follow.
        .accessibilityValue(current ?? "")
    }
    .focusable()
    .focusEffectDisabled()
    .focused($focused)
    .onAppear { focused = true }
    .onKeyPress(.leftArrow) { step(-1) }
    .onKeyPress(.rightArrow) { step(1) }
    .onKeyPress(.escape) { close(); return .handled }
    .onChange(of: current, initial: true) { prefetchNeighbors() }
    #if os(iOS)
    .statusBarHidden()
    #endif
  }

  private var index: Int? {
    current.flatMap { id in photos.firstIndex { $0.id == id } }
  }

  private func step(_ by: Int) -> KeyPress.Result {
    guard let index, photos.indices.contains(index + by) else { return .ignored }
    withAnimation { current = photos[index + by].id }
    return .handled
  }

  private func prefetchNeighbors() {
    guard let index else { return }
    for i in [index - 1, index + 1] where photos.indices.contains(i) {
      if let r = Self.large(photos[i]) { library.prefetch(r) }
    }
  }
}

/// One photo, as large as it fits.
private struct Page: View {
  let library: Library
  let photo: Photo
  let isCurrent: Bool
  @State private var image: CGImage?
  @State private var zoomed = false
  @Environment(\.displayScale) private var scale

  var body: some View {
    GeometryReader { geometry in
      let maxPixels = Int((max(geometry.size.width, geometry.size.height) * scale).rounded(.up))
      ZStack {
        if let image {
          picture(image)
        } else {
          ProgressView().tint(.white)
        }
        if photo.kind == .video {
          Image(systemName: "play.circle.fill")
            .font(.system(size: 64))
            .foregroundStyle(.white.opacity(0.85))
            .shadow(radius: 4)
        }
      }
      .frame(width: geometry.size.width, height: geometry.size.height)
      .task(id: "\(photo.id)@\(maxPixels)") { await load(maxPixels: maxPixels) }
    }
    .accessibilityElement()
    .accessibilityLabel(photo.title.isEmpty ? (photo.kind == .video ? "Video" : "Photo") : photo.title)
    // For the UI tests to find a photo and see whether it's zoomed.
    .accessibilityIdentifier("viewer.photo.\(photo.id)")
    .accessibilityValue(zoomed ? "zoomed" : "fit")
  }

  /// The image, zoomable if it's a photo on iOS.  A video's poster isn't:
  /// the play button over it is the thing to touch.
  @ViewBuilder private func picture(_ image: CGImage) -> some View {
    #if os(iOS)
    if photo.kind == .photo {
      ZoomableImage(image: image, isCurrent: isCurrent) { zoomed = $0 }
    } else {
      Image(decorative: image, scale: 1).resizable().scaledToFit()
    }
    #else
    Image(decorative: image, scale: 1).resizable().scaledToFit()
    #endif
  }

  /// Shows the grid image, which is here already, then the large one.
  private func load(maxPixels: Int) async {
    guard maxPixels > 0 else { return }
    if image == nil, let small = photo.renditions[Thumbnails.rendition] {
      image = await library.images.image(small, maxPixels: max(small.width, small.height))
    }
    if let large = Viewer.large(photo), large.blobId != photo.renditions[Thumbnails.rendition]?.blobId {
      let fits = min(maxPixels, max(large.width, large.height))
      if let better = await library.images.image(large, maxPixels: fits) { image = better }
    }
  }
}
