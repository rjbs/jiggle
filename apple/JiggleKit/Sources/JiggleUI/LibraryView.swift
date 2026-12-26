import JiggleKit
import SwiftUI

/// The library once it's open: the first sync's progress, then the photos,
/// the albums, and search, as tabs on an iPhone and a sidebar on the Mac.
struct LibraryView: View {
  let library: Library
  let showSettings: () -> Void
  /// Shows the uploader, where there is one: on iOS.
  let showUploads: (() -> Void)?

  enum Tabs: Hashable {
    case photos, albums, search
  }

  @State private var tab: Tabs = .photos
  @State private var query = ""
  @State private var searching = false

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
      TabView(selection: $tab) {
        Tab("Photos", systemImage: "photo.on.rectangle", value: .photos) {
          LibrarySection(library: library, title: "Jiggle", showSettings: showSettings, showUploads: showUploads) {
            if library.stack.isEmpty {
              ContentUnavailableView("No public photos", systemImage: "photo.on.rectangle")
            } else {
              PhotoGrid(library: library, photos: library.stack)
            }
          }
        }
        Tab("Albums", systemImage: "rectangle.stack", value: .albums) {
          LibrarySection(library: library, title: "Albums", showSettings: showSettings, showUploads: showUploads) {
            AlbumList(library: library)
          }
        }
        Tab(value: .search, role: .search) {
          LibrarySection(library: library, title: "Search", showSettings: showSettings, showUploads: showUploads) {
            SearchResults(library: library, query: query)
          }
        }
      }
      .tabViewStyle(.sidebarAdaptable)
      // On a TabView with a search tab, the field goes where the system
      // puts search: in the tab bar on an iPhone.
      .searchable(text: $query, isPresented: $searching, prompt: "Titles, descriptions, tags")
      .focusedSceneValue(\.find, FindAction {
        tab = .search
        searching = true
      })
    }
  }
}

/// One tab's worth: its own navigation, its title, the settings and send
/// buttons on iOS, and the status of things behind it.
struct LibrarySection<Content: View>: View {
  let library: Library
  let title: String
  let showSettings: () -> Void
  /// Shows the uploader, where there is one.
  let showUploads: (() -> Void)?
  @ViewBuilder var content: Content
  @State private var path: [AlbumLink] = []

  var body: some View {
    NavigationStack(path: $path) {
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
          if let showUploads {
            ToolbarItem(placement: .primaryAction) {
              Button("Send Photos", systemImage: "arrow.up.circle", action: showUploads)
                .accessibilityIdentifier("upload.open")
            }
          }
          ToolbarItem(placement: .primaryAction) {
            Button("Settings", systemImage: "gear", action: showSettings)
          }
        }
        #endif
    }
    .environment(\.showAlbum) { link in
      // A photo opened from an album links to that album, too.
      if path.last != link { path.append(link) }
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
