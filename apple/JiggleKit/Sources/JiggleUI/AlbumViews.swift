import JiggleKit
import SwiftUI

/// A way to an album, by id, for navigation: the album itself may change
/// while it's shown.
struct AlbumLink: Hashable {
  var id: String
}

extension EnvironmentValues {
  /// Goes to an album from wherever this is, for what can't be a
  /// `NavigationLink` because it's shown over the navigation, not in it.
  @Entry var showAlbum: @MainActor (AlbumLink) -> Void = { _ in }
}

/// The albums the site lists, in its order, as its album page shows them: a
/// grid of square covers, each with its title and how many photos it has.
struct AlbumList: View {
  let library: Library

  var body: some View {
    if !library.isIndexed {
      ProgressView()
    } else if library.albumList.isEmpty {
      ContentUnavailableView("No albums", systemImage: "rectangle.stack")
    } else {
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 16) {
          ForEach(library.albumList) { album in
            NavigationLink(value: AlbumLink(id: album.id)) {
              AlbumCell(library: library, album: album)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("album.\(album.id)")
          }
        }
        .padding()
      }
    }
  }
}

private struct AlbumCell: View {
  let library: Library
  let album: Album

  var body: some View {
    let count = library.photos(of: album).count
    VStack(alignment: .leading, spacing: 2) {
      Color.clear
        .aspectRatio(1, contentMode: .fit)
        .overlay {
          if let cover = library.cover(of: album) {
            CoverImage(library: library, photo: cover)
          }
        }
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 6))
      Text(album.title)
        .font(.headline)
        .lineLimit(2)
      Text(count == 1 ? "1 photo" : "\(count) photos")
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A photo's grid image filling a frame, cropped to it.
private struct CoverImage: View {
  let library: Library
  let photo: Photo
  @State private var image: CGImage?
  @Environment(\.displayScale) private var scale

  var body: some View {
    GeometryReader { geometry in
      let maxPixels = Int((max(geometry.size.width, geometry.size.height) * scale).rounded(.up))
      ZStack {
        if let image {
          Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFill()
        }
      }
      .frame(width: geometry.size.width, height: geometry.size.height)
      .clipped()
      .task(id: "\(photo.id)@\(maxPixels)") {
        guard maxPixels > 0, let rendition = photo.renditions[Thumbnails.rendition] else { return }
        image = await library.images.image(rendition, maxPixels: maxPixels)
      }
    }
  }
}

/// One album: its description, then its photos in its own order.
struct AlbumView: View {
  let library: Library
  let album: Album

  var body: some View {
    PhotoGrid(library: library, photos: library.photos(of: album)) {
      if !album.description.isEmpty {
        Text(Self.markdown(album.description))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding()
      }
    }
    .navigationTitle(album.title)
  }

  /// An album's description, which is Markdown, as styled text.  Only the
  /// inline parts are drawn as such, emphasis and links; anything that
  /// won't parse is shown as written.
  static func markdown(_ text: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
  }
}
