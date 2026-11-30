import JiggleKit
import SwiftUI

/// The library once it's open: the first sync's progress, then the photos
/// and the albums, as tabs on an iPhone and a sidebar on the Mac.
struct LibraryView: View {
  let library: Library
  let showSettings: () -> Void

  var body: some View {
    switch library.phase {
    case .syncing(let fetched, let total):
      Group {
        if let total, total > 0 {
          ProgressView("Syncing photos…", value: Double(fetched), total: Double(total))
            .padding()
        } else {
          ProgressView("Syncing photos…")
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .failed(let message):
      ContentUnavailableView("Can't read the library", systemImage: "exclamationmark.triangle", description: Text(message))
    case .ready:
      TabView {
        Tab("Photos", systemImage: "photo.on.rectangle") {
          LibrarySection(library: library, title: "Jiggle", showSettings: showSettings) {
            if library.stack.isEmpty {
              ContentUnavailableView("No public photos", systemImage: "photo.on.rectangle")
            } else {
              PhotoGrid(library: library, photos: library.stack)
            }
          }
        }
        Tab("Albums", systemImage: "rectangle.stack") {
          LibrarySection(library: library, title: "Albums", showSettings: showSettings) {
            AlbumList(library: library)
          }
        }
      }
      .tabViewStyle(.sidebarAdaptable)
    }
  }
}

/// One tab's worth: its own navigation, its title, the settings button on
/// iOS, and the status of things behind it.
struct LibrarySection<Content: View>: View {
  let library: Library
  let title: String
  let showSettings: () -> Void
  @ViewBuilder var content: Content

  var body: some View {
    NavigationStack {
      content
        .safeAreaInset(edge: .bottom) {
          StatusBar(library: library)
        }
        .navigationTitle(title)
        .navigationDestination(for: AlbumLink.self) { link in
          if let album = library.albums[link.id] {
            AlbumView(library: library, album: album)
          } else {
            ContentUnavailableView("No such album", systemImage: "rectangle.stack")
          }
        }
        #if os(iOS)
        .toolbar {
          ToolbarItem(placement: .primaryAction) {
            Button("Settings", systemImage: "gear", action: showSettings)
          }
        }
        #endif
    }
  }
}

/// What's going on behind the stack, shown only while something is: a
/// sync that's failing, and the grid's images still coming.
private struct StatusBar: View {
  let library: Library

  var body: some View {
    let thumbnails = library.thumbnails
    VStack(spacing: 4) {
      // The failure itself is whatever the transport said, which can be a
      // whole NSError, so it's only offered as help, not shown.
      if let failure = library.syncFailure {
        Label("Can't sync with the server", systemImage: "wifi.exclamationmark")
          .help(failure)
      }
      if thumbnails.present < thumbnails.wanted {
        Label("Keeping images: \(thumbnails.present) of \(thumbnails.wanted)", systemImage: "arrow.down.circle")
          .monospacedDigit()
          .help(thumbnails.failure ?? "")
      }
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
    .padding(.vertical, 6)
    .padding(.horizontal, 12)
    .background(.regularMaterial, in: Capsule())
    .opacity(library.syncFailure == nil && thumbnails.present >= thumbnails.wanted ? 0 : 1)
    .padding(.bottom, 8)
  }
}
