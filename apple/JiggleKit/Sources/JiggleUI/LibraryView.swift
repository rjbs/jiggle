import JiggleKit
import SwiftUI

/// The library once it's open.  For now it says how the sync stands and
/// what's in the mirror; the stack of photos replaces it (#40).
struct LibraryView: View {
  let library: Library
  let showSettings: () -> Void

  var body: some View {
    NavigationStack {
      Group {
        switch library.phase {
        case .syncing(let fetched, let total):
          if let total, total > 0 {
            ProgressView("Syncing photos…", value: Double(fetched), total: Double(total))
              .padding()
          } else {
            ProgressView("Syncing photos…")
          }
        case .failed(let message):
          ContentUnavailableView("Can't read the library", systemImage: "exclamationmark.triangle", description: Text(message))
        case .ready:
          ContentUnavailableView {
            Label("\(library.stack.count) public photos", systemImage: "photo.stack")
          } description: {
            Text("\(library.photos.count) photos in all, and \(library.albums.count) albums.")
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        if let failure = library.syncFailure {
          Label(failure, systemImage: "wifi.exclamationmark")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding()
        }
      }
      .navigationTitle("Jiggle")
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
