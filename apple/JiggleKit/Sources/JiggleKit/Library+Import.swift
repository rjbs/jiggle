import CryptoKit
import Foundation
import Jinx
import JinxJSON
import JinxWire

/// A refusal from the server: a method error, or a `SetError` on the one
/// object a call was about.
public struct ServerRefusal: Error, LocalizedError, Hashable {
  public var type: String
  public var detail: String?
  /// For `alreadyExists`, the photo that has the file already.
  public var existingId: String?

  public var errorDescription: String? {
    [type, detail].compactMap(\.self).joined(separator: ": ")
  }

  init(_ error: MethodError) {
    self.type = error.type
    self.detail = error.description
  }

  init?(setError json: JSONValue?) {
    guard let json, let type = json["type"]?.stringValue else { return nil }
    self.type = type
    self.detail = json["description"]?.stringValue
    self.existingId = json["existingId"]?.stringValue
  }
}

/// What came of asking the server to import a file.
public enum ImportOutcome: Hashable, Sendable {
  /// A new photo was made, and the server is reading the file into it.
  case importing(photoId: String)
  /// The library has this file already, as the original of this photo,
  /// or the file being imported into it.
  case alreadyInLibrary(photoId: String)
}

// Importing goes to the server directly, not through the mirror: it's a
// method of its own, `Photo/import`, and the photo it makes reaches the
// mirror by the next sync, which is asked for at once.  This is the only
// way the client changes the library.
extension Library {
  /// Imports a file, as `jiggle ingest` does: the file's content is sent
  /// only if the server doesn't have it.  An upload's blob id is `O` and
  /// the SHA-256 of its bytes, so the import is tried first, and the file
  /// uploaded only if the server answers `blobNotFound`.
  ///
  /// The photo made is `pending`.  Whether its import succeeds is learned
  /// later, from the mirror: see `Photo.isImported`.  Throws a
  /// `ServerRefusal` for a file the server won't take, such as one that
  /// isn't a photo or a video (`invalidPhoto`).
  public func importFile(at file: URL, name: String?, modified: Date?, contentType: String) async throws -> ImportOutcome {
    let blobId = try await Self.originalBlobId(of: file)
    do {
      return try await requestImport(blobId: blobId, name: name, modified: modified)
    } catch let refusal as ServerRefusal where refusal.type == "blobNotFound" {
      let uploaded = try await upload(file, contentType: contentType)
      return try await requestImport(blobId: uploaded, name: name, modified: modified)
    }
  }

  private func requestImport(blobId: String, name: String?, modified: Date?) async throws -> ImportOutcome {
    var photo: [String: JSONValue] = ["blobId": .string(blobId)]
    if let name { photo["name"] = .string(name) }
    if let modified { photo["modified"] = .string(modified.formatted(.iso8601)) }
    let result = try await call("Photo/import", ["photos": .object(["new": .object(photo)])])
    if let id = result["created"]?["new"]?["id"]?.stringValue {
      syncNow()
      return .importing(photoId: id)
    }
    let refusal = ServerRefusal(setError: result["notCreated"]?["new"])
      ?? ServerRefusal(MethodError(type: "serverFail", description: "no answer for the photo"))
    if refusal.type == "alreadyExists", let existing = refusal.existingId {
      return .alreadyInLibrary(photoId: existing)
    }
    throw refusal
  }

  /// Uploads a file, streaming it from disk rather than reading it all
  /// into memory, since a video may be hundreds of megabytes.  Returns the
  /// blob id the server gave it.
  private func upload(_ file: URL, contentType: String) async throws -> String {
    let session = try await currentSession()
    guard let url = session.uploadUrl.expand(["accountId": accountId]) else {
      throw JMAPError.badSession("uploadUrl")
    }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue(contentType, forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    // A large upload outlasts the transport's fifteen-second limit, which
    // is for API calls.
    request.timeoutInterval = 3600
    let (body, response) = try await URLSession.shared.upload(for: request, fromFile: file)
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      throw ServerRefusal(MethodError(type: "uploadFailed", description: "the server answered \(status)"))
    }
    return try UploadResponse(json: try JSONValue(parsing: body)).blobId
  }

  /// The blob id the server gives a file as an upload: `O` and the
  /// SHA-256 of its bytes, which is read a megabyte at a time.
  nonisolated static func originalBlobId(of file: URL) async throws -> String {
    try await Task.detached(priority: .utility) {
      let handle = try FileHandle(forReadingFrom: file)
      defer { try? handle.close() }
      var hash = SHA256()
      while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
        hash.update(data: chunk)
      }
      return "O" + hash.finalize().map { String(format: "%02x", $0) }.joined()
    }.value
  }

  /// One method call to the server, with the account filled in; the
  /// response's arguments, or the method error as a refusal.
  func call(_ method: String, _ arguments: [String: JSONValue]) async throws -> JSONValue {
    let session = try await currentSession()
    var args = arguments
    args["accountId"] = .string(accountId)
    let request = Request(
      using: [Session.coreCapability, jiggleCapability],
      methodCalls: [Invocation(name: method, arguments: .object(args), callId: "0")]
    )
    let response = try await transport.send(request, to: session.apiUrl)
    guard let first = response.response(to: "0") else {
      throw ServerRefusal(MethodError(type: "serverFail", description: "no response"))
    }
    do {
      return try first.result()
    } catch {
      throw ServerRefusal(error)
    }
  }

  private func currentSession() async throws -> Session {
    if let session { return session }
    let fetched = try await transport.fetchSession()
    session = fetched
    return fetched
  }
}
