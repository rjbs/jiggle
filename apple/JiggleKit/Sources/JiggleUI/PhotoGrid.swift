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
  /// Whether the viewer has the photo, so its tile is to be empty.  That's
  /// from when the viewer is on the screen, not when it's asked for, or the
  /// tile would blink.
  @State private var lifted = false
  @State private var tiles = Tiles()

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
      aspectRatios: stack.map(\.aspectRatio),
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
                  setViewing(true)
                } label: {
                  Tile(library: library, photo: photo, tiles: tiles)
                    .opacity(lifted && photo.id == current ? 0 : 1)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tile.\(photo.id)")
                .frame(width: row.height * photo.aspectRatio, height: row.height)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
      .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
      .onChange(of: current) { _, id in
        // As the viewer moves, the grid behind it keeps the photo's row in
        // sight, for the photo to go back to.  It scrolls no more than that
        // takes, so closing the viewer where it was opened leaves the grid
        // as it was.
        guard viewing, let id,
              let i = stack.firstIndex(where: { $0.id == id }),
              let row = layout.rows.first(where: { $0.range.contains(i) }) else { return }
        proxy.scrollTo(row.range.lowerBound)
      }
    }
    #if os(iOS)
    .fullScreenCover(isPresented: $viewing) {
      lifted = false
    } content: {
      Viewer(library: library, photos: stack, current: $current, tiles: tiles) { setViewing(false) }
        .onAppear { lifted = true }
        // The viewer has its own, which lets the grid show through.
        .presentationBackground(.clear)
    }
    #else
    .overlay {
      if viewing {
        Viewer(library: library, photos: stack, current: $current) { setViewing(false) }
      }
    }
    // The window's toolbar is over the viewer, not under it.  In an album,
    // its back button leaves the album, not the photo.  The rest of it has
    // to stay: hiding it all would hide the window's own buttons.
    .navigationBarBackButtonHidden(viewing)
    .toolbar(removing: viewing ? .title : nil)
    #endif
  }

  /// Opens or closes the viewer, which does its own animation, so the
  /// system's is turned off.
  private func setViewing(_ open: Bool) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      viewing = open
      if !open { lifted = false }
    }
  }
}

extension Photo {
  /// The photo's shape, from the rendition the grid draws, which is turned
  /// upright already.  A photo without one is drawn square.
  var aspectRatio: Double {
    guard let r = renditions[Thumbnails.rendition], r.height > 0 else { return 1 }
    return Double(r.width) / Double(r.height)
  }
}

/// One photo in the grid: its image once it's here, a plain tile until
/// then, and a mark on a video.
private struct Tile: View {
  let library: Library
  let photo: Photo
  /// Told where the tile is, and what's in it.
  let tiles: Tiles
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
        // A private photo is marked, so that one shown only because of the
        // "show private photos" setting isn't mistaken for a published one.
        // GH#46.
        if photo.visibility == "private" {
          Image(systemName: "eye.slash")
            .font(.caption2)
            .foregroundStyle(.white)
            .shadow(radius: 2)
            .padding(6)
            .accessibilityLabel("Private")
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
        tiles.images[photo.id] = image
      }
    }
    #if os(iOS)
    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tiles.frames[photo.id] = $0 }
    .onDisappear { tiles.forget(photo.id) }
    #endif
    .accessibilityElement()
    .accessibilityLabel([
      photo.title.isEmpty ? (photo.kind == .video ? "Video" : "Photo") : photo.title,
      photo.visibility == "private" ? "Private" : nil,
    ].compactMap { $0 }.joined(separator: ", "))
  }
}

extension PhotoGrid where Header == EmptyView {
  init(library: Library, photos: [Photo]) {
    self.init(library: library, photos: photos) { EmptyView() }
  }
}
