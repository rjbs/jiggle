import Testing
@testable import JiggleKit

// checkLayout lays out photos of these aspect ratios 100 wide, aiming for
// rows 50 high with a gap of 2, and checks each row's photos (by
// position) and height, to a hundredth.
func checkLayout(_ ratios: [Double], rows expected: [(Range<Int>, Double)], sourceLocation: SourceLocation = #_sourceLocation) {
  let rows = JustifiedLayout(aspectRatios: ratios, width: 100, targetHeight: 50, gap: 2).rows
  #expect(rows.map(\.range) == expected.map(\.0), sourceLocation: sourceLocation)
  for (row, (_, height)) in zip(rows, expected) {
    #expect(abs(row.height - height) < 0.01, "\(row.range): \(row.height), not \(height)", sourceLocation: sourceLocation)
  }
}

@Test func layout() {
  // Two squares at 50, with the gap, are 102 wide: one to a row, the first
  // scaled up to fill it, and the last left at the target height.
  checkLayout([1, 1], rows: [(0..<1, 100), (1..<2, 50)])

  // Narrower photos share a row, scaled up to fill it, less its two gaps.
  // The same row is left alone when it's the last.
  checkLayout([0.5, 0.5, 0.5, 0.5, 0.5], rows: [(0..<3, 96 / 1.5), (3..<5, 50)])
  checkLayout([0.5, 0.5, 0.5], rows: [(0..<3, 50)])

  // A short last row keeps the target height.
  checkLayout([0.6, 0.6, 0.6, 1], rows: [(0..<3, 96 / 1.8), (3..<4, 50)])

  // A panorama too wide to fit is shrunk to the width, in a row of its own.
  checkLayout([0.5, 4, 0.5], rows: [(0..<1, 100 / 0.5), (1..<2, 25), (2..<3, 50)])

  checkLayout([], rows: [])
}
