import CoreGraphics
import Testing
@testable import JiggleKit

// A page of round numbers: the details take 550 of it, leaving 450 for a
// photo, the top 50 of it under the status bar.
let page = ViewerLayout(page: CGSize(width: 400, height: 1000), topInset: 50)

// checkFrame checks where a photo of the given shape is drawn on the page
// when it's placed as given.
func checkFrame(_ placement: PhotoPlacement, aspectRatio: CGFloat, is expected: CGRect, sourceLocation: SourceLocation = #_sourceLocation) {
  let size = page.fitted(aspectRatio: aspectRatio)
  let frame = CGRect(
    x: page.page.width / 2 + placement.offset.width - size.width * placement.scale / 2,
    y: page.page.height / 2 + placement.offset.height - size.height * placement.scale / 2,
    width: size.width * placement.scale,
    height: size.height * placement.scale
  )
  let off = [frame.minX - expected.minX, frame.minY - expected.minY, frame.width - expected.width, frame.height - expected.height]
  #expect(off.allSatisfy { abs($0) < 0.001 }, "\(frame), not \(expected)", sourceLocation: sourceLocation)
}

@Test func photoAtRest() {
  checkFrame(.rest, aspectRatio: 2, is: CGRect(x: 0, y: 400, width: 400, height: 200))
  checkFrame(.rest, aspectRatio: 0.25, is: CGRect(x: 75, y: 0, width: 250, height: 1000))
}

@Test func photoRaisedForDetails() {
  checkFrame(page.raised(aspectRatio: 2, reveal: 0), aspectRatio: 2, is: CGRect(x: 0, y: 400, width: 400, height: 200))
  checkFrame(page.raised(aspectRatio: 2, reveal: 1), aspectRatio: 2, is: CGRect(x: 0, y: 150, width: 400, height: 200))
  checkFrame(page.raised(aspectRatio: 1, reveal: 1), aspectRatio: 1, is: CGRect(x: 0, y: 50, width: 400, height: 400))
  checkFrame(page.raised(aspectRatio: 400.0 / 430, reveal: 1), aspectRatio: 400.0 / 430, is: CGRect(x: 0, y: 20, width: 400, height: 430))
  checkFrame(page.raised(aspectRatio: 0.5, reveal: 1), aspectRatio: 0.5, is: CGRect(x: 0, y: -175, width: 400, height: 800))
  checkFrame(page.raised(aspectRatio: 0.5, reveal: 0.5), aspectRatio: 0.5, is: CGRect(x: 0, y: -37.5, width: 400, height: 800))
  checkFrame(page.raised(aspectRatio: 0.25, reveal: 1), aspectRatio: 0.25, is: CGRect(x: 75, y: -275, width: 250, height: 1000))
}

@Test func photoOverItsTile() {
  let tile = CGRect(x: 10, y: 700, width: 100, height: 50)
  checkFrame(page.covering(tile, aspectRatio: 2), aspectRatio: 2, is: tile)
}

// checkUnderFinger checks that whatever was touched is still under the
// finger once it's been dragged.
func checkUnderFinger(from start: CGPoint, by translation: CGSize, scale: CGFloat, sourceLocation: SourceLocation = #_sourceLocation) {
  let p = page.dragged(from: start, by: translation)
  let x = page.page.width / 2 + (start.x - page.page.width / 2) * p.scale + p.offset.width
  let y = page.page.height / 2 + (start.y - page.page.height / 2) * p.scale + p.offset.height
  #expect(abs(p.scale - scale) < 0.001, sourceLocation: sourceLocation)
  #expect(abs(x - start.x - translation.width) < 0.001, sourceLocation: sourceLocation)
  #expect(abs(y - start.y - translation.height) < 0.001, sourceLocation: sourceLocation)
}

@Test func photoFollowsTheFinger() {
  checkUnderFinger(from: CGPoint(x: 200, y: 500), by: .zero, scale: 1)
  checkUnderFinger(from: CGPoint(x: 50, y: 450), by: CGSize(width: 30, height: 300), scale: 0.75)
  checkUnderFinger(from: CGPoint(x: 390, y: 100), by: CGSize(width: -80, height: 900), scale: 0.5)
  checkUnderFinger(from: CGPoint(x: 200, y: 500), by: CGSize(width: 10, height: -200), scale: 1)
}

@Test func backdropFades() {
  #expect(page.backdrop(draggedBy: .zero) == 1)
  #expect(page.backdrop(draggedBy: CGSize(width: 300, height: -50)) == 1)
  #expect(abs(page.backdrop(draggedBy: CGSize(width: 0, height: 175)) - 0.5) < 0.001)
  #expect(page.backdrop(draggedBy: CGSize(width: 0, height: 800)) == 0)
}

@Test func lettingGoOfAPhoto() {
  #expect(page.dismisses(draggedBy: 150, velocity: 0))
  #expect(page.dismisses(draggedBy: 20, velocity: 900))
  #expect(!page.dismisses(draggedBy: 60, velocity: 0))
  #expect(!page.dismisses(draggedBy: 200, velocity: -1000))
}

@Test func lettingGoOfDetails() {
  #expect(page.opensDetails(from: 0, draggedBy: -200, velocity: 0))
  #expect(page.opensDetails(from: 0, draggedBy: -20, velocity: -1000))
  #expect(!page.opensDetails(from: 0, draggedBy: -50, velocity: 0))
  #expect(!page.opensDetails(from: 0, draggedBy: -300, velocity: 2000))
  #expect(!page.opensDetails(from: 1, draggedBy: 200, velocity: 0))
  #expect(page.opensDetails(from: 1, draggedBy: 50, velocity: 0))
  #expect(page.reveal(from: 1, draggedBy: -100) == 1)
  #expect(page.reveal(from: 0, draggedBy: -275) == 0.5)
}
