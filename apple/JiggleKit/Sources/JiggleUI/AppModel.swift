import JiggleKit
import SwiftUI

/// The app's one connection: the server named in settings, and the
/// library opened on it.  The App owns it, not a window, so on macOS the
/// window can close and open again without syncing afresh.
@MainActor @Observable
public final class AppModel {
  /// A server URL of the right shape, for a field's placeholder.
  public static let exampleServer = "https://jiggle.example.ts.net"

  /// The server's URL, as the user typed it.  Empty until it's set.
  public private(set) var serverURL: String
  public private(set) var library: Library?
  #if os(iOS)
  /// Sends photos from this iPhone to the library.  It's kept here, not in
  /// the sheet that shows it, so sending goes on with the sheet closed.
  private(set) var uploader: Uploader?
  #endif
  /// Why the last attempt to open the library failed, if it did.
  public private(set) var openFailure: String?
  @ObservationIgnored private var opening: Task<Void, Never>?

  public init() {
    serverURL = UserDefaults.standard.string(forKey: "serverURL") ?? ""
  }

  /// Opens the library, if nothing has tried yet.
  public func openIfNeeded() {
    if opening == nil { reopen() }
  }

  /// Connects to a server, remembering it for next time.
  public func connect(to url: String) {
    serverURL = url
    UserDefaults.standard.set(url, forKey: "serverURL")
    reopen()
  }

  /// Closes the library, if one is open, and opens the server's again.
  public func reopen() {
    opening?.cancel()
    opening = Task { await open() }
  }

  private func open() async {
    library?.stop()
    library = nil
    #if os(iOS)
    uploader = nil
    #endif
    openFailure = nil
    if serverURL.isEmpty { return }
    guard let url = URL(string: serverURL), url.host() != nil else {
      openFailure = "\"\(serverURL)\" isn't a server URL."
      return
    }
    do {
      let opened = try await Library.open(server: url, directory: Library.directory(for: url))
      if Task.isCancelled { return }
      opened.accountChanged = { [weak self] in self?.reopen() }
      opened.start()
      library = opened
      #if os(iOS)
      uploader = Uploader(library: opened)
      #endif
    } catch {
      if Task.isCancelled { return }
      openFailure = error.localizedDescription
    }
  }
}
