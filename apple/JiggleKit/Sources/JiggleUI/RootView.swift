import JiggleKit
import SwiftUI

/// The whole app in a window: the library once it is open, the failure if
/// it isn't, and the connection attempt in between.
public struct JiggleRootView: View {
  let model: AppModel
  @State private var showingSettings = false
  @State private var showingUploads = false
  @Environment(\.scenePhase) private var scenePhase

  private var showUploads: (() -> Void)? {
    #if os(iOS)
    return { showingUploads = true }
    #else
    return nil
    #endif
  }

  public init(model: AppModel) {
    self.model = model
  }

  public var body: some View {
    Group {
      if let library = model.library {
        LibraryView(library: library, showSettings: { showingSettings = true }, showUploads: showUploads)
      } else if model.serverURL.isEmpty {
        ContentUnavailableView {
          Label("No server", systemImage: "server.rack")
        } description: {
          Text("Tell Jiggle which server to sync from.")
        } actions: {
          settingsButton
        }
      } else if let openFailure = model.openFailure {
        ContentUnavailableView {
          Label("Can't reach the server", systemImage: "wifi.exclamationmark")
        } description: {
          Text(openFailure)
        } actions: {
          Button("Try Again") { model.reopen() }
          settingsButton
        }
      } else {
        ProgressView("Connecting to \(model.serverURL)…")
      }
    }
    .task { model.openIfNeeded() }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { model.library?.syncNow() }
    }
    #if os(iOS)
    .sheet(isPresented: $showingSettings) {
      SettingsView(model: model)
    }
    .sheet(isPresented: $showingUploads) {
      if let uploader = model.uploader { UploadView(uploader: uploader) }
    }
    #endif
  }

  @ViewBuilder private var settingsButton: some View {
    #if os(macOS)
    SettingsLink { Text("Settings…") }
    #else
    Button("Settings…") { showingSettings = true }
    #endif
  }
}

/// What a server's copy is, said under the field that names the server.
let serverFieldFooter = "Jiggle keeps a copy of each server's library.  Changing the server switches to that server's copy, syncing it afresh if there isn't one yet."

#if os(iOS)
/// The iOS settings sheet: the server, with Cancel and Done.
struct SettingsView: View {
  let model: AppModel
  @State private var draft = ""
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Server", text: $draft, prompt: Text(AppModel.exampleServer))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
        } footer: {
          Text(serverFieldFooter)
        }
        Section {
          Toggle("Show private photos", isOn: privateBinding)
        } footer: {
          Text("The site never publishes a private photo.  This shows them here, so a photo that will never be on the site can still be looked up and shown to someone.")
        }
      }
      .navigationTitle("Settings")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            model.connect(to: draft.trimmingCharacters(in: .whitespaces))
            dismiss()
          }
        }
      }
    }
    .onAppear { draft = model.serverURL }
  }

  /// Binds the setting straight to the library, so that turning it on redraws
  /// what is behind the sheet at once.  With no library open there is nothing
  /// to show, and the binding is inert.
  private var privateBinding: Binding<Bool> {
    Binding(
      get: { model.library?.showsPrivate ?? false },
      set: { model.library?.setShowsPrivate($0) }
    )
  }
}
#endif

#if os(macOS)
/// The macOS Settings window: the server as it is, with an Edit… button
/// that opens a sheet with Cancel and OK.  Applying the field as it is
/// typed would reconnect on every keystroke.
public struct JiggleSettingsView: View {
  let model: AppModel
  @State private var editing = false

  public init(model: AppModel) {
    self.model = model
  }

  public var body: some View {
    Form {
      Section {
        LabeledContent("Server") {
          Text(model.serverURL.isEmpty ? "None" : model.serverURL)
            .textSelection(.enabled)
            .multilineTextAlignment(.trailing)
        }
        HStack(alignment: .top) {
          Text(serverFieldFooter)
            .font(.callout)
            .foregroundStyle(.secondary)
          Spacer()
          Button("Edit…") { editing = true }
        }
      }
      Section {
        Toggle("Show private photos", isOn: privateBinding)
      } footer: {
        Text("The site never publishes a private photo.  This shows them here, so a photo that will never be on the site can still be looked up.")
      }
      if let failure = model.openFailure {
        Label(failure, systemImage: "wifi.exclamationmark")
          .foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
    .frame(width: 520)
    .sheet(isPresented: $editing) {
      ServerEditor(model: model)
    }
  }

  private var privateBinding: Binding<Bool> {
    Binding(
      get: { model.library?.showsPrivate ?? false },
      set: { model.library?.setShowsPrivate($0) }
    )
  }
}

/// The sheet that changes the server.  OK connects to it.
private struct ServerEditor: View {
  let model: AppModel
  @State private var draft = ""
  @Environment(\.dismiss) private var dismiss

  private var trimmed: String { draft.trimmingCharacters(in: .whitespaces) }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Server")
        .font(.headline)
      TextField("Server", text: $draft, prompt: Text(AppModel.exampleServer))
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
        .frame(width: 400)
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }
          .keyboardShortcut(.cancelAction)
        Button("OK") {
          model.connect(to: trimmed)
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(trimmed.isEmpty)
      }
    }
    .padding(20)
    .onAppear { draft = model.serverURL }
  }
}
#endif
