import Foundation

extension Library {
  /// The directory a server's library lives in, under Application
  /// Support: one per server, so pointing the app at another server never
  /// mixes two libraries.  The copy left behind stays until it's removed.
  public nonisolated static func directory(for server: URL) throws -> URL {
    let base = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    )
    let name = [server.host() ?? "server", server.port.map(String.init)].compactMap(\.self).joined(separator: "-")
    return base.appending(path: "Jiggle").appending(path: name)
  }
}
