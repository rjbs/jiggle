import JiggleKit
import SwiftUI

/// Photos in a justified grid like the site's, with something above them,
/// if anything, such as an album's description.  Rows are laid out from the
/// photos' sizes before any image arrives, and each image is fetched as its
/// row comes near the screen.  A photo opens the viewer, which moves
/// through these photos in this order.
struct PhotoGrid<Header: View>: View {
  let library: Library
  let photos: [Photo]
  @ViewBuilder var header: Header
  @State private var width: Double = 0
  /// The photo the viewer shows, by id, while it's open.
  @State private var current: String?
  @State private var viewing = false

  static var gap: Double { 2 }

  /// The row height aimed for: a third of the width, so a phone shows
  /// about three landscape photos to a row, but no taller than the site's
  /// rows, nor so short a photo is hard to make out.
  static func targetHeight(for width: Double) -> Double {
    min(240, max(110, width / 3))
  }

  var body: some View {
    let stack = photos
    let layout = JustifiedLayout(
      aspectRatios: stack.map(Self.aspectRatio),
      width: width,
      targetHeight: Self.targetHeight(for: width),
      gap: Self.gap
    )
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: Self.gap) {
          header
          ForEach(layout.rows, id: \.range.lowerBound) { row in
            HStack(spacing: Self.gap) {
              ForEach(stack[row.range]) { photo in
                Button {
                  current = photo.id
                  viewing = true
                } label: {
                  Tile(library: library, photo: photo)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tile.\(photo.id)")
                .frame(width: row.height * Self.aspectRatio(photo), height: row.height)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
      .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
      .onChange(of: viewing) { _, isViewing in
        // Closing the viewer leaves the grid showing the photo it ended
        // on, which may be far from the one that was tapped.
        guard !isViewing, let id = current,
              let i = stack.firstIndex(where: { $0.id == id }),
              let row = layout.rows.first(where: { $0.range.contains(i) }) else { return }
        proxy.scrollTo(row.range.lowerBound, anchor: .center)
      }
    }
    #if os(iOS)
    .fullScreenCover(isPresented: $viewing) {
      Viewer(library: library, photos: stack, current: $current) { viewing = false }
    }
    #else
    .overlay {
      if viewing {
        Viewer(library: library, photos: stack, current: $current) { viewing = false }
      }
    }
    #endif
  }

  /// A photo's shape, from the rendition the grid draws, which is turned
  /// upright already.  A photo without one is drawn square.
  static func aspectRatio(_ photo: Photo) -> Double {
    guard let r = photo.renditions[Thumbnails.rendition], r.height > 0 else { return 1 }
    return Double(r.width) / Double(r.height)
  }
}

/// One photo in the grid: its image once it's here, a plain tile until
/// then, and a mark on a video.
private struct Tile: View {
  let library: Library
  let photo: Photo
  @State private var image: CGImage?
  @Environment(\.displayScale) private var scale

  var body: some View {
    GeometryReader { geometry in
      let maxPixels = Int((max(geometry.size.width, geometry.size.height) * scale).rounded(.up))
      ZStack(alignment: .bottomLeading) {
        Rectangle().fill(.quaternary)
        if let image {
          Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFill()
        }
        if photo.kind == .video {
          Image(systemName: "play.fill")
            .font(.caption)
            .foregroundStyle(.white)
            .shadow(radius: 2)
            .padding(6)
        }
      }
      .frame(width: geometry.size.width, height: geometry.size.height)
      .clipped()
      .task(id: "\(photo.id)@\(maxPixels)") {
        guard maxPixels > 0, let rendition = photo.renditions[Thumbnails.rendition] else { return }
        if let cached = library.images.cached(rendition, maxPixels: maxPixels) {
          image = cached
        } else {
          image = await library.images.image(rendition, maxPixels: maxPixels)
        }
      }
    }
    .accessibilityElement()
    .accessibilityLabel(photo.title.isEmpty ? (photo.kind == .video ? "Video" : "Photo") : photo.title)
  }
}

extension PhotoGrid where Header == EmptyView {
  init(library: Library, photos: [Photo]) {
    self.init(library: library, photos: photos) { EmptyView() }
  }
}
