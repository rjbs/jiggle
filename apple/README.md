# Jiggle for iOS and macOS

One SwiftUI app for both platforms, nearly all of it in the `JiggleKit`
package so the two share everything they can.  It's shaped like
[Juke's](https://github.com/rjbs/Juke/tree/main/apple).

- **JiggleKit** keeps the library: a [Jinx](https://github.com/rjbs/jinx)
  mirror of the server's Photos and Albums, and an in-memory index kept
  current from Jinx's change stream.  Once it has a mirror, it opens from
  that without waiting for the server, showing the front of the stack while
  it reads the rest.  It changes nothing on the server.
- **JiggleUI** is the views, shared by both platforms.
- **App/** is the entry point, and `project.yml` describes the app target
  for [XcodeGen](https://github.com/yonaskolb/XcodeGen).
- **Art/icon.png** is the app's icon at full size, a full-bleed opaque
  square.  `Art/make-icons` (run from `apple/`, needs ImageMagick) scales
  it into `App/Assets.xcassets/AppIcon.appiconset`: one 1024-pixel image
  for iOS, and the sizes macOS still wants listed one by one.

Jinx is a sibling checkout, at `../../../Jinx` from `JiggleKit`.

## Building

    cd apple
    xcodegen                   # writes Jiggle.xcodeproj, which isn't committed
    open Jiggle.xcodeproj

or from the command line:

    xcodebuild -project Jiggle.xcodeproj -scheme Jiggle -destination platform=macOS -derivedDataPath build build

Jinx needs iOS 27, so the simulator needs an iOS 27 runtime.

The app has no server until it's given one in its settings: the server's
tailnet URL, like `https://jiggle.example.ts.net`, which the device
reaches by Tailscale.  On macOS, Settings… is under the app menu (⌘,).
The Mac app has one window, Window → Jiggle or ⌘0.  The photos, the
albums, and search are tabs on an iPhone and a sidebar on the Mac, and
Edit → Find (⌘F) goes to search.  On iOS, Send Photos, the arrow
beside Settings, sends photos from the photo library to the server, as
`jig ingest` does, and then can delete from the iPhone those the server
has imported.  Each server's library is kept in its own directory under
Application Support, so changing the server keeps the old copy.

A photo in the stack opens full screen; a swipe, or an arrow key, moves
through the stack, and the back button or Escape goes back to it.  A tap
or a click hides the controls, or shows them: the title and date, Share,
which gives another app a JPEG with no metadata, and Details, which brings
up what's known about the photo, with a link to each album it's in.  On
iOS, the rest works as it does in the Photos app:

- a drag down takes the photo along with the finger, and letting go puts it
  back in its place in the grid
- a drag up brings up the details, under the photo, which is cropped if it's
  too tall to fit above them, and a drag down puts them away
- a pinch or a double tap zooms into a photo, and a drag then pans it

A video plays in place, with the system's controls, until it ends or is
left.  It's streamed from the server and not kept, so it can't be played
offline.

With a TV or another display connected to an iPhone or iPad, by cable or by
AirPlay mirroring, a photo that's open fills that display, without the
controls.  It follows as the viewer moves, and plays the video that the
viewer plays.  A photo is drawn there from its original, once that's here,
for its resolution and, on a display that has it, its high dynamic range.
The device doesn't sleep meanwhile.  Zooming in and the
details stay on the device.  With no photo open, the display mirrors the
device, as usual.

The app can be pointed at a server with a launch argument, `-serverURL`,
which lands in the same `UserDefaults` key the settings write.

## Testing

    cd apple/JiggleKit
    swift test

The tests that need a server run only when `JIGGLE_TEST_SERVER` names
one.  They sync a fresh mirror and check what's in it against what the
scratch server serves, so point them at that:

    bin/scratch-server --fresh     # from the repository's top: var/scratch on :8740
    JIGGLE_TEST_SERVER=http://localhost:8740 swift test

## UI tests

`UITests/` drives the iOS app in the simulator against a server: it opens
a photo from the stack, swipes through, zooms in, brings up its details,
and drags it away again, opens an album, searches, and sends a photo,
saving screenshots along the way.  Sending
imports a photo into the scratch library, and the test destroys it
afterward, so the library is as it was.

    bin/scratch-server --fresh     # from the repository's top
    cd apple
    bin/ui-test                    # every UI test
    bin/ui-test testViewer         # some of them
    bin/ui-test --tv testPresenting testVideo    # with a TV connected

`bin/ui-test` prints how each test went, keeps xcodebuild's full output in
`build/ui-test/xcodebuild.log`, and exports the screenshots to
`build/ui-test/screenshots`, named by test and step.  It uses a simulator
called "Jiggle iPhone", making one if there isn't one.  Before each run it
puts a new photo of random pixels into the simulator's photo library, for
the test to send, and grants the app access to the photo library.

## Releasing to TestFlight

This needs a paid Apple Developer Program membership on the team named in
`project.yml`, and an app in App Store Connect whose bundle ID is
`systems.semiotic.jiggle`.  Internal testers get every build without
Apple's review; install the TestFlight app on each device, signed in with
the same Apple ID.

Then, for each build, from a clean working tree:

    cd apple
    bin/release

That archives the app, signs it for distribution, and uploads it.  The
build number is the number of commits on HEAD, so commit before
releasing; the version shown to testers is `MARKETING_VERSION` in
`project.yml`.  App Store Connect takes some minutes to process an
upload, then TestFlight offers it.  `bin/release --no-upload` stops
short, leaving an `.ipa` under `build/release`.

## Installing without TestFlight

    cd apple
    bin/install            # the Mac app, into ~/Applications
    bin/install --phone    # the iOS app, onto the paired iPhone

This builds in Release with development signing, from the command line.
The Mac install refuses to replace a copy that's running.  `--phone` needs
the device paired and in Developer Mode; `--device NAME` picks one other
than the only iPhone.
