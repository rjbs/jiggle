import JiggleKit
import SwiftUI

/// The stack one photo at a time, filling the screen, in the grid's order:
/// a swipe, or an arrow key, moves to the next or the one before.  On iOS,
/// it works as the Photos app does:
///
/// - a tap shows the controls, or hides them
/// - a drag down takes the photo along with the finger, the grid showing
///   through behind it, and letting go puts it back in its place there
/// - a drag up moves the photo to the top of the screen, and brings up its
///   details below it
/// - a pinch or a double tap zooms into a photo
///
/// A video plays in place, with the system's controls, from a tap on its
/// play mark until it ends or is left.
///
/// Each photo is shown first from its grid image, which is kept on the
/// device, and then from its largest rendition once that's here, and the
/// neighbors' are fetched ahead so a swipe needn't wait.
struct Viewer: View {
  let library: Library
  let photos: [Photo]
  /// The photo showing, by id: set to open the viewer at a photo, and
  /// changed by the viewer as it moves.
  @Binding var current: String?
  /// The grid's tiles, for a photo to come from and go back to.  Without
  /// them, or without the photo's tile, it fades in and out.
  var tiles: Tiles?
  /// Called once the viewer has nothing left on the screen.
  let close: () -> Void

  @State private var motion = ViewerMotion()
  @FocusState private var focused: Bool
  @Environment(\.showAlbum) private var showAlbum
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { geometry in
      let insets = geometry.safeAreaInsets
      let layout = ViewerLayout(
        page: CGSize(
          width: geometry.size.width + insets.leading + insets.trailing,
          height: geometry.size.height + insets.top + insets.bottom
        ),
        topInset: insets.top
      )
      ZStack {
        Backdrop(motion: motion, layout: layout)
          .ignoresSafeArea()
        pager(layout)
          .ignoresSafeArea()
        if let photo = index.map({ photos[$0] }) {
          DetailsDrawer(library: library, photo: photo, motion: motion, layout: layout) { album in
            leave { showAlbum(album) }
          }
            .ignoresSafeArea()
          ViewerControls(library: library, photo: photo, thumbnail: tiles?.images[photo.id], motion: motion) { leave() }
        }
      }
      #if os(iOS)
      .gesture(VerticalDrag { wants($0, layout) } action: { dragged($0, $1, layout) })
      #endif
    }
    .environment(\.colorScheme, .dark)
    .focusable()
    .focusEffectDisabled()
    .focused($focused)
    .onAppear {
      focused = true
      withAnimation(ViewerMotion.landing) { motion.landed = false }
    }
    .onKeyPress(.leftArrow) { step(-1) }
    .onKeyPress(.rightArrow) { step(1) }
    .onKeyPress(.escape) { leave(); return .handled }
    // The grid is still there behind this, but VoiceOver isn't to find it.
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) { leave() }
    // The system's player has a button that closes the viewer itself.
    .onDisappear { motion.playback.stop() }
    .onChange(of: current, initial: true) {
      motion.photo = index.map { photos[$0] }
      if motion.playback.photoId != current { motion.playback.stop() }
      prefetchNeighbors()
    }
    #if os(iOS)
    .presentsExternally(library: library, motion: motion)
    #endif
  }

  private func pager(_ layout: ViewerLayout) -> some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(photos) { photo in
          Page(
            library: library, photo: photo, isCurrent: photo.id == current, motion: motion, layout: layout,
            tiles: reduceMotion ? nil : tiles, thumbnail: tiles?.images[photo.id]
          )
          .containerRelativeFrame([.horizontal, .vertical])
        }
      }
      .scrollTargetLayout()
    }
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: $current)
    .scrollIndicators(.hidden)
  }

  private var index: Int? {
    current.flatMap { id in photos.firstIndex { $0.id == id } }
  }

  private func step(_ by: Int) -> KeyPress.Result {
    guard let index, photos.indices.contains(index + by) else { return .ignored }
    withAnimation { current = photos[index + by].id }
    return .handled
  }

  private func prefetchNeighbors() {
    guard let index else { return }
    for i in [index - 1, index + 1] where photos.indices.contains(i) {
      if let r = photos[i].largestImage { library.prefetch(r) }
    }
  }

  /// Puts the photo back in the grid, from wherever it is, and closes, and
  /// then does whatever comes next, if anything.
  private func leave(then next: @escaping () -> Void = {}) {
    guard !motion.landed else { return }
    motion.playback.stop()
    withAnimation(ViewerMotion.landing) {
      motion.landed = true
      motion.reveal = 0
    } completion: {
      close()
      next()
    }
  }

  #if os(iOS)
  /// Whether a drag up or down is the viewer's.  It isn't if the photo is
  /// zoomed, when it pans, or if the details can scroll that way.
  private func wants(_ drag: VerticalDrag.Value, _ layout: ViewerLayout) -> Bool {
    if motion.landed || motion.zoomed != nil && motion.zoomed == current { return false }
    if motion.detailed, drag.start.y > layout.page.height - layout.detailsHeight {
      return drag.velocity.y > 0 && motion.detailsAtTop
    }
    return true
  }

  /// Follows a drag, which does the one thing it started out doing: if
  /// the details are open or it started upward, it moves them, and if not,
  /// it takes the photo away.
  private func dragged(_ phase: VerticalDrag.Phase, _ drag: VerticalDrag.Value, _ layout: ViewerLayout) {
    if phase == .began, !motion.detailed, drag.velocity.y > 0 {
      motion.drag = .init(start: drag.start, translation: drag.translation)
      return
    }
    let down = drag.translation.height
    let start: CGFloat = motion.detailed ? 1 : 0
    switch phase {
    case .began, .changed:
      if motion.drag != nil {
        motion.drag?.translation = drag.translation
      } else {
        motion.reveal = layout.reveal(from: start, draggedBy: down)
      }
    case .ended:
      if motion.drag == nil {
        motion.setDetailed(layout.opensDetails(from: start, draggedBy: down, velocity: drag.velocity.y))
      } else if layout.dismisses(draggedBy: down, velocity: drag.velocity.y) {
        leave()
      } else {
        withAnimation(ViewerMotion.settling) { motion.drag = nil }
      }
    case .cancelled:
      withAnimation(ViewerMotion.settling) { motion.drag = nil }
      motion.setDetailed(motion.detailed)
    }
  }
  #endif
}

/// The black behind the photo, which lets the grid show through as the
/// photo is dragged away.
private struct Backdrop: View {
  let motion: ViewerMotion
  let layout: ViewerLayout

  var body: some View {
    Color.black
      .opacity(motion.landed ? 0 : motion.drag.map { layout.backdrop(draggedBy: $0.translation) } ?? 1)
  }
}

/// The photo's details, which come up from the bottom of the screen.
private struct DetailsDrawer: View {
  let library: Library
  let photo: Photo
  let motion: ViewerMotion
  let layout: ViewerLayout
  let showAlbum: (AlbumLink) -> Void

  var body: some View {
    ScrollView {
      PhotoDetails(library: library, photo: photo, showsMap: motion.reveal > 0, showAlbum: showAlbum)
    }
    .id(photo.id)
    // Room for the controls, which are over the details.
    .contentMargins(.bottom, 80, for: .scrollContent)
    .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { motion.detailsAtTop = $1 }
    // Not the page's width, which would make the viewer wider than the safe
    // area it's laid out in, and push everything in it to one side.
    .frame(maxWidth: .infinity)
    .frame(height: layout.detailsHeight)
    .background(Color(white: 0.11), in: UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20))
    .offset(y: (1 - motion.reveal) * layout.detailsHeight)
    .frame(maxHeight: .infinity, alignment: .bottom)
    .opacity(motion.reveal > 0 ? 1 : 0)
    .allowsHitTesting(motion.detailed)
    .accessibilityHidden(!motion.detailed)
  }
}

/// What's over the photo until a tap hides it: at the top, the way back
/// and what the photo is; at the bottom, what can be done with it.
private struct ViewerControls: View {
  let library: Library
  let photo: Photo
  let thumbnail: CGImage?
  let motion: ViewerMotion
  let close: () -> Void
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

  private static let size: CGFloat = 44

  /// Whether a video is playing with the system's controls in the same
  /// places as these, one of which closes the viewer.
  private var systemControls: Bool {
    #if os(iOS)
    motion.playback.photoId != nil
    #else
    false
    #endif
  }

  var body: some View {
    let shown = !motion.isLeaving && (motion.detailed || !systemControls && (motion.controls || voiceOver))
    ZStack {
      if shown { controls.transition(.opacity) }
    }
    .animation(.easeInOut(duration: 0.2), value: shown)
    #if os(iOS)
    // The grid has a status bar, so it's back as soon as the grid is.  With
    // the details open, it would be on top of the photo.
    .statusBarHidden((!shown || motion.detailed) && !motion.isLeaving)
    #endif
  }

  private var controls: some View {
    VStack {
      HStack(spacing: 12) {
        button("Back", systemImage: "chevron.backward", action: close)
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("viewer.close")
        Spacer(minLength: 0)
        // The details have both of these, larger.
        if !motion.detailed { caption }
        Spacer(minLength: 0)
        // As wide as the button, to keep the caption in the middle.
        Color.clear.frame(width: Self.size, height: Self.size)
      }
      Spacer()
      HStack {
        if photo.kind == .photo {
          ShareLink(item: SharedPhoto(library: library, photo: photo), preview: preview) {
            icon("Share", systemImage: "square.and.arrow.up")
          }
          .buttonStyle(.plain)
          .glassEffect(.regular.interactive(), in: .circle)
          .accessibilityIdentifier("viewer.share")
        }
        Spacer()
        button("Details", systemImage: motion.detailed ? "info.circle.fill" : "info.circle") {
          motion.setDetailed(!motion.detailed)
        }
        .accessibilityIdentifier("viewer.details")
      }
    }
    .foregroundStyle(.white)
    .padding(.horizontal)
    .padding(.vertical, 8)
  }

  private var caption: some View {
    VStack(spacing: 1) {
      Text(photo.displayTitle)
        .font(.subheadline.weight(.semibold))
      if !photo.title.isEmpty, let date = photo.displayDate {
        Text(date)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .lineLimit(1)
    .padding(.horizontal, 16)
    .frame(minHeight: Self.size)
    .glassEffect(.regular, in: .capsule)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("viewer.caption")
  }

  private func button(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
    Button(action: action) { icon(title, systemImage: systemImage) }
      .buttonStyle(.plain)
      .glassEffect(.regular.interactive(), in: .circle)
  }

  private func icon(_ title: String, systemImage: String) -> some View {
    Label(title, systemImage: systemImage)
      .labelStyle(.iconOnly)
      .font(.title3)
      .frame(width: Self.size, height: Self.size)
      .contentShape(.circle)
  }

  private var preview: SharePreview<Image, Never> {
    let image = thumbnail.map { Image(decorative: $0, scale: 1) } ?? Image(systemName: "photo")
    return SharePreview(photo.displayTitle, image: image)
  }
}

/// One photo, as large as it fits, or wherever a gesture has put it.
private struct Page: View {
  let library: Library
  let photo: Photo
  let isCurrent: Bool
  let motion: ViewerMotion
  let layout: ViewerLayout
  let tiles: Tiles?
  /// The image in the photo's tile, to draw until there's a better one.
  let thumbnail: CGImage?
  @State private var image: CGImage?
  @State private var zoomed = false
  @Environment(\.displayScale) private var scale

  var body: some View {
    let maxPixels = Int((max(layout.page.width, layout.page.height) * scale).rounded(.up))
    let aspectRatio = CGFloat(photo.aspectRatio)
    // The tile matters only when the photo is on it, or on its way.
    let tile = isCurrent && motion.landed ? tiles?.frames[photo.id] : nil
    let placement = placement(aspectRatio: aspectRatio, tile: tile)
    ZStack {
      if let image = image ?? thumbnail {
        picture(image)
      } else {
        ProgressView().tint(.white)
      }
      if photo.kind == .video {
        if motion.playback.photoId != photo.id {
          Button { motion.playback.play(photo, from: library) } label: {
            Image(systemName: "play.circle.fill")
              .font(.system(size: 64))
              .foregroundStyle(.white.opacity(0.85))
              .shadow(radius: 4)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Play")
          .accessibilityIdentifier("viewer.play")
          .opacity(motion.landed ? 0 : 1)
          .overlay(alignment: .bottom) {
            if motion.playback.failedId == photo.id {
              Text("Can't play the video")
                .font(.subheadline)
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: .capsule)
                .offset(y: 44)
            }
          }
        } else if let player = motion.playback.player {
          SystemPlayer(player: player)
        } else {
          ProgressView().tint(.white)
        }
      }
    }
    .frame(width: layout.page.width, height: layout.page.height)
    .scaleEffect(placement.scale)
    .offset(placement.offset)
    .opacity(isCurrent && motion.landed && tile == nil ? 0 : 1)
    .task(id: "\(photo.id)@\(maxPixels)") { await load(maxPixels: maxPixels) }
    .accessibilityElement(children: photo.kind == .video ? .contain : .ignore)
    .accessibilityLabel(photo.title.isEmpty ? (photo.kind == .video ? "Video" : "Photo") : photo.title)
    // For the UI tests to find a photo and see whether it's zoomed.
    .accessibilityIdentifier("viewer.photo.\(photo.id)")
    .accessibilityValue(zoomed ? "zoomed" : "fit")
  }

  private func placement(aspectRatio: CGFloat, tile: CGRect?) -> PhotoPlacement {
    if let tile { return layout.covering(tile, aspectRatio: aspectRatio) }
    if isCurrent, let drag = motion.drag { return layout.dragged(from: drag.start, by: drag.translation) }
    return layout.raised(aspectRatio: aspectRatio, reveal: motion.reveal)
  }

  /// The image, zoomable if it's a photo on iOS.  A video's poster isn't:
  /// the play button over it is the thing to touch.
  @ViewBuilder private func picture(_ image: CGImage) -> some View {
    #if os(iOS)
    if photo.kind == .photo {
      ZoomableImage(
        image: image, isCurrent: isCurrent, canZoom: !motion.detailed && !motion.isLeaving,
        zoomChanged: {
          zoomed = $0
          if $0 { motion.zoomed = photo.id } else if motion.zoomed == photo.id { motion.zoomed = nil }
        },
        tapped: { motion.tapped() }
      )
    } else {
      still(image)
    }
    #else
    still(image)
    #endif
  }

  private func still(_ image: CGImage) -> some View {
    Image(decorative: image, scale: 1).resizable().scaledToFit()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(.rect)
      .onTapGesture { motion.tapped() }
  }

  /// Shows the grid image, which is here already, then the large one.
  private func load(maxPixels: Int) async {
    guard maxPixels > 0 else { return }
    if image == nil, let small = photo.renditions[Thumbnails.rendition] {
      image = await library.images.image(small, maxPixels: max(small.width, small.height))
    }
    if let large = photo.largestImage, large.blobId != photo.renditions[Thumbnails.rendition]?.blobId {
      let fits = min(maxPixels, max(large.width, large.height))
      if let better = await library.images.image(large, maxPixels: fits) { image = better }
    }
  }
}
