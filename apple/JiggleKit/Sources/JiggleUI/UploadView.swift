#if os(iOS)
import JiggleKit
import PhotosUI
import SwiftUI

/// Choosing photos to send, and seeing how they're getting on: each is
/// sent, then imported by the server, after which the ones imported can
/// be deleted from the iPhone.
struct UploadView: View {
  let uploader: Uploader
  @State private var picked: [PhotosPickerItem] = []
  @State private var deleteFailure: String?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        if let problem = uploader.accessProblem {
          Section {
            Label(problem, systemImage: "lock")
              .foregroundStyle(.secondary)
          }
        }
        Section {
          PhotosPicker(
            selection: $picked,
            matching: .any(of: [.images, .videos]),
            photoLibrary: .shared()
          ) {
            Label("Choose Photos…", systemImage: "photo.badge.plus")
          }
          .accessibilityIdentifier("upload.choose")
        } footer: {
          Text("Photos are sent as they were taken, and arrive pending, as from jiggle ingest.  One the library has already isn't sent again.")
        }
        if !uploader.items.isEmpty {
          Section {
            ForEach(uploader.items) { item in
              Row(name: item.name, status: uploader.status(of: item))
            }
          }
          Section {
            let deletable = uploader.deletable.count
            Button(role: .destructive) {
              Task {
                do {
                  try await uploader.deleteImported()
                  deleteFailure = nil
                } catch {
                  deleteFailure = error.localizedDescription
                }
              }
            } label: {
              Label(deletable == 1 ? "Delete 1 Photo from iPhone" : "Delete \(deletable) Photos from iPhone", systemImage: "trash")
            }
            .disabled(deletable == 0)
            Button("Clear Finished") { uploader.clearFinished() }
          } footer: {
            Text(deleteFailure ?? "Only photos the library has finished importing are deleted.  They stay in Recently Deleted for 30 days.")
          }
        }
      }
      .navigationTitle("Send Photos")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
      .onChange(of: picked) { _, items in
        guard !items.isEmpty else { return }
        uploader.add(items.compactMap(\.itemIdentifier))
        picked = []
      }
    }
  }
}

private struct Row: View {
  let name: String
  let status: Uploader.Status

  var body: some View {
    HStack {
      VStack(alignment: .leading) {
        Text(name)
          .lineLimit(1)
          .truncationMode(.middle)
        if case .failed(let why) = status {
          Text(why)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      Spacer()
      switch status {
      case .waiting:
        Text("Waiting").foregroundStyle(.secondary)
      case .sending:
        ProgressView()
      case .importing:
        Label("Importing", systemImage: "hourglass").foregroundStyle(.secondary)
      case .imported:
        Label("Imported", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
      case .failed(let why):
        Label("Failed", systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.red)
          .accessibilityValue(why)
      }
    }
    .labelStyle(.titleAndIcon)
    .font(.callout)
  }
}
#endif
