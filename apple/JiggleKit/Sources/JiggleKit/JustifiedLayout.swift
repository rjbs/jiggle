import Foundation

/// A justified grid, laid out as the site's is: every photo in a row has
/// the same height, and every row but the last fills the width.
///
/// It's the rule CSS flexbox follows for the site's grid.  Each photo's
/// width at the target height is its basis, and a row takes photos until
/// the next one's basis won't fit; then the row is scaled to fill the
/// width, so it ends up at least the target height.  A photo too wide to
/// fit at all has a row of its own, shrunk to the width.  The last row
/// keeps the target height rather than being stretched, unless it too
/// overflows.
public struct JustifiedLayout: Equatable, Sendable {
  public struct Row: Equatable, Sendable {
    /// The positions, in the list laid out, of the row's photos.
    public var range: Range<Int>
    public var height: Double
  }

  public var rows: [Row]

  /// Lays out photos of these aspect ratios (width over height) across
  /// `width`, aiming for rows `targetHeight` high, with `gap` between
  /// photos in a row.
  public init(aspectRatios: [Double], width: Double, targetHeight: Double, gap: Double) {
    rows = []
    guard width > 0, targetHeight > 0 else { return }
    var start = 0
    while start < aspectRatios.count {
      var end = start + 1
      var basis = aspectRatios[start] * targetHeight
      while end < aspectRatios.count {
        let next = basis + gap + aspectRatios[end] * targetHeight
        if next > width { break }
        basis = next
        end += 1
      }
      let ratios = aspectRatios[start..<end].reduce(0, +)
      let fills = (width - gap * Double(end - start - 1)) / ratios
      let isLast = end == aspectRatios.count
      rows.append(Row(range: start..<end, height: isLast ? min(fills, targetHeight) : fills))
      start = end
    }
  }
}
