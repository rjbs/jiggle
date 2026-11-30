import JiggleKit
import SwiftUI

/// What a search finds, as it's typed: the photos in a grid like the
/// stack's, newest first, which the viewer moves through in that order.
struct SearchResults: View {
  let library: Library
  let query: String

  var body: some View {
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty {
      ContentUnavailableView(
        "Search photos", systemImage: "magnifyingglass",
        description: Text("Find photos by the words in their titles, descriptions, and tags.")
      )
    } else {
      let found = library.search(trimmed)
      if found.isEmpty {
        ContentUnavailableView.search(text: trimmed)
      } else {
        PhotoGrid(library: library, photos: found) {
          Text(found.count == 1 ? "1 photo" : "\(found.count) photos")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .accessibilityIdentifier("search.count")
        }
      }
    }
  }
}
