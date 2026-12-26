import JiggleKit
import MapKit
import SwiftUI

/// What's known about a photo, as the site's page for it shows, and what
/// only its owner sees: the file it came from, and a private location.
struct PhotoDetails: View {
  let library: Library
  let photo: Photo
  /// Whether to draw the map, which isn't worth doing while the details
  /// are out of sight.
  let showsMap: Bool
  /// Called with an album that's been chosen from those the photo is in.
  let showAlbum: (AlbumLink) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 6) {
        Text(photo.displayTitle)
          .font(.title2.bold())
          .accessibilityIdentifier("details.title")
        if !photo.description.isEmpty {
          Text(AlbumView.markdown(photo.description))
        }
      }
      VStack(alignment: .leading, spacing: 10) {
        // Without a title, the date is up there in its place.
        if !photo.title.isEmpty, let date = photo.displayDate {
          Label(date, systemImage: "calendar")
        }
        if !photo.isPublic {
          Label(photo.visibility.capitalized, systemImage: "eye.slash")
        }
        let albums = library.albums(with: photo)
        if !albums.isEmpty {
          Label {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(albums) { album in
                Button { showAlbum(AlbumLink(id: album.id)) } label: {
                  Text(album.title)
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 6)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityIdentifier("details.album.\(album.id)")
              }
            }
          } icon: {
            Image(systemName: "rectangle.stack")
          }
        }
        if !photo.tags.isEmpty {
          Label(photo.tags.joined(separator: ", "), systemImage: "tag")
        }
        if let original = photo.original {
          file(original)
        }
      }
      if let location = photo.location {
        map(location)
      }
    }
    .frame(maxWidth: 640, alignment: .leading)
    .frame(maxWidth: .infinity)
    .padding(20)
  }

  @ViewBuilder private func file(_ original: Original) -> some View {
    let size = original.width.flatMap { w in original.height.map { h in "\(w) × \(h)" } }
    let facts = [size, original.size.map { Int64($0).formatted(.byteCount(style: .file)) }, original.displayDuration]
      .compactMap { $0 }
    if original.name != nil || !facts.isEmpty {
      Label {
        VStack(alignment: .leading, spacing: 2) {
          if let name = original.name { Text(name) }
          if !facts.isEmpty {
            Text(facts.joined(separator: " · "))
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
        }
      } icon: {
        Image(systemName: photo.kind == .video ? "video" : "photo")
      }
    }
  }

  private func map(_ location: Location) -> some View {
    let place = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
    return VStack(alignment: .leading, spacing: 8) {
      if location.isPrivate {
        Label("Private location, not on the site", systemImage: "lock")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      ZStack {
        Rectangle().fill(.quaternary)
        if showsMap {
          Map(initialPosition: .region(MKCoordinateRegion(center: place, latitudinalMeters: 1500, longitudinalMeters: 1500)), interactionModes: []) {
            Marker("", coordinate: place)
          }
          // A drag that starts on the map is a drag of the details.
          .allowsHitTesting(false)
        }
      }
      .frame(height: 180)
      .clipShape(RoundedRectangle(cornerRadius: 12))
      .accessibilityElement()
      .accessibilityLabel("Map of where it was taken")
    }
  }
}

/// A photo as something to give another app: a JPEG, written only once
/// it's asked for.
struct SharedPhoto: Transferable {
  let library: Library
  let photo: Photo

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .jpeg) { shared in
      SentTransferredFile(try await shared.library.shareableFile(for: shared.photo))
    }
  }
}
