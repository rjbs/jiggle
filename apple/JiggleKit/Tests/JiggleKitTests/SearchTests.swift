import Foundation
import JinxJSON
import JinxStore
import Testing
@testable import JiggleKit

// described makes a public Photo with words to search.
func described(_ id: String, title: String = "", description: String = "", tags: [String] = []) -> Photo {
  Photo(key: LocalKey(0), id: id, value: .object([
    "type": "photo", "visibility": "public",
    "title": .string(title), "description": .string(description),
    "tags": .object(Dictionary(uniqueKeysWithValues: tags.map { ($0, JSONValue.bool(true)) })),
  ]))!
}

let searchable = [
  described("cake", title: "Sachertorte", description: "At the *Café* Sacher."),
  described("menu", title: "Dinner menu", tags: ["vienna", "high-st"]),
  described("beer", description: "A Stiegl, in Vienna.", tags: ["beer"]),
]

// checkSearch checks which of the photos above a query finds, in order.
func checkSearch(_ query: String, finds expected: [String], sourceLocation: SourceLocation = #_sourceLocation) {
  #expect(Library.search(query, in: searchable).map(\.id) == expected, sourceLocation: sourceLocation)
}

@Test func search() {
  checkSearch("sacher", finds: ["cake"])
  checkSearch("SACHERTORTE", finds: ["cake"])
  checkSearch("cafe", finds: ["cake"])
  checkSearch("vienna", finds: ["menu", "beer"])
  checkSearch("vienna beer", finds: ["beer"])
  checkSearch("  beer   vienna ", finds: ["beer"])
  checkSearch("high st", finds: ["menu"])
  checkSearch("high-st", finds: ["menu"])
  checkSearch("vienna salzburg", finds: [])
  checkSearch("", finds: [])
  checkSearch("   ", finds: [])
}
