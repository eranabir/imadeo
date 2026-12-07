# Imadeo native iOS

`Imadeo` is the complete standalone iOS application. Its production bundle is
`app.imadeo.mobile`; Debug uses `app.imadeo.mobile.nativeqa` to isolate testing.
It builds SwiftUI, UIKit, PhotoKit, AVKit, MapKit, Security, Network and
BackgroundTasks. It has no React Native, Expo, JavaScript bundle or WebView.
The existing `mobile/` React Native client remains available for Android and as
migration history. The old `ImadeoNativePrototype` scheme is only a test fixture.

## Navigation and media

The root follows Triplogy's native tab pattern: automatic system TabView,
never minimizing the bar on supported systems, independent navigation stacks
and a native accent. Library, Search, Browse, People & Pets and Settings retain
their navigation state while switching. Account/server boundaries recreate the
shell; private-vault expiry resets protected Settings navigation.

The local Library opens from persisted credentials without a server request.
PhotoKit reads metadata off the main thread, indexes all authorized photos and
videos, and requests only visible thumbnails. Limited access, Settings recovery,
live library updates, a photo grid, date/name/type ordering, day and multiple
selection are supported. UIKit owns safe areas and toolbars, including the
viewer action controls that previously overlapped the system status column.
Local and remote viewers use bounded UIPageViewControllers, native photo zoom,
native video, filmstrips, original sharing, metadata and explicit backup feedback.

Page backgrounds use the same theme canvas, including the system rail. Section
navigation uses the established inline UIKit tab-bar component, rather than a
replacement menu or stock segmented picker. `SectionTabs.swift` owns its pure
native port; `NativePageStyle` keeps page and scroll backgrounds consistent.
The UIKit Library owns its safe-area layout once; the SwiftUI wrapper must not
inset it a second time. Both viewers reserve a bounded bottom filmstrip and
keep their filename/actions inside the safe photo canvas. Check the geometry
regression test on both phone and Duo layouts before changing these components.

Theme colors and radii are generated from `mobile/src/theme.ts` by
`scripts/generate-native-theme.mjs`; run its `--check` mode before release.

## Authentication, backup and privacy

One API actor owns the serialized session. It reads the existing Expo SecureStore
Keychain records and installation marker, keeps credentials bound to the saved
server, removes migrated legacy tokens, and persists a refresh request ID before
rotating. Concurrent 401s share rotation. Storage failures retain the same retry
ID; only confirmed refresh revocation expires the session. Requests carry native
Bearer headers and omit cookies. Saved LAN/public routes are checked in parallel;
SSID preference and Bonjour discovery are supported.

The native backup engine exports PhotoKit/iCloud originals to temporary files,
streams multipart data from disk, sends the original filename, MIME, device ID
and capture/modification dates, and checkpoints every successful file. Server
checksums remain authoritative. Manual all/selected/single-item backup, automatic
foreground work, opportunistic BGProcessing, stop/retry, a per-file queue and
separate photo/video cellular preferences are implemented. Wi-Fi is identified
by interface type rather than the network's cost flag. Large backups still
benefit from keeping the app open; iOS controls background execution time.

Server-backed IDs and Trash exclusions reconcile before upload and refresh in
the background without blocking Library. Native bookkeeping is scoped by
server/account/device; only matching scoped legacy exclusions are imported.
An explicit selection can restore an intentionally excluded backup. Account or
server changes cancel and await active work. Removing the current device stops
automatic backup so the device is not immediately recreated by the next run.

Biometric login is optional. A privacy shield covers inactive snapshots;
backgrounding locks the account when enabled and revokes private-vault access.
Unlocks use an epoch to prevent a late biometric result reopening a changed
account. Vault expiry clears private image caches and protected navigation.
Exported temporary originals are deleted when sharing completes or is dismissed.

## Feature map

| Area | Native implementation |
| --- | --- |
| Browse | Photos, folders and hierarchy, albums, devices, favorites, archived media, sharing, native places map |
| Collections | Paging, date/name/type ordering, grid/list, day/multiple photo selection, multiple container deletion |
| Containers | Create, rename, move, share, lock/unlock, recoverable deletion; root destinations |
| Media actions | Favorite, archive, rename, rotate, lock, Trash, move/copy to album/folder, share with users, export/save originals, metadata |
| Search | Semantic content, filename, subject and city/place search, matching folders/albums |
| People & pets | Kind/name filtering, named/unnamed subjects, renaming, kind correction, galleries, assignment/reassignment and detachment |
| Locked | Vault status, setup/unlock/lock, protected media/folders/albums, grant expiry and relock |
| Account | Identity, quota/storage/free space, password change, sign-out, deletion preview and grace receipt, successor and server-lockout checks |
| Preferences | System/light/dark, grid/list, video autoplay, automatic backup, photo/video cellular rules, biometric login |
| Phone deletion | Native Photos confirmation, uploaded-status distinction, server copy retained |

## Development and verification

Requirements: Xcode, XcodeGen, Node/Yarn; no CocoaPods or Metro for the native app.
Boot a simulator and run `yarn dev:ios` (`IMADEO_SIMULATOR_ID` selects one).
Debug isolation means signing into the simulator does not alter the phone app.

```sh
node scripts/generate-native-theme.mjs --check
swift test --package-path native-ios
swift test --package-path mobile/modules/imadeo-browse-tabs
xcodegen generate --spec native-ios/project.yml
node native-ios/TestSupport/server.mjs
# In another terminal, seed a simulator with a test image and grant QA Photos access:
xcrun simctl addmedia booted mobile/assets/icon.png
# The video UI test uses an identifiable, recent synthetic movie:
ffmpeg -y -i native-ios/TestSupport/video.mp4 -c copy \
  -metadata creation_time=2027-01-01T00:00:00Z /tmp/imadeo-native-video150.mp4
xcrun simctl addmedia booted /tmp/imadeo-native-video150.mp4
ffmpeg -y -i native-ios/TestSupport/video.mp4 -vf "crop=320:180,transpose=clock" \
  -c:v libx264 -pix_fmt yuv420p -c:a copy \
  -metadata creation_time=2027-01-03T00:00:00Z /tmp/imadeo-portrait-video.mp4
xcrun simctl addmedia booted /tmp/imadeo-portrait-video.mp4
xcrun simctl privacy booted grant photos app.imadeo.mobile.nativeqa
xcodebuild -project native-ios/Imadeo.xcodeproj -scheme Imadeo \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max' \
  CODE_SIGN_IDENTITY=- test
```

Simulator tests require signing-to-run-locally: disabling signing also removes
Keychain access. The fixture flag is compiled only into the isolated Debug app.
It uses synthetic metadata for 22,680 server photos and streams a real test photo
through the native upload path. It never accesses production accounts.

Validated: native Release archive; Core policy/address/session tests; API session,
rotation/retry/revocation/server-isolation and partial-failure tests; distant
viewer access directly to page 378 without earlier pages; native five-tab
navigation with preserved Account stack; streamed single-photo backup with
visible success and an upload rejection shown above the viewer; existing Expo Keychain entry migration; offline saved-session launch with local Photos still usable.
These are automated simulator/fixture checks. They do not establish physical
animation FPS, a 22,680-item physical PhotoKit benchmark, live-NAS backup success,
or every permission/background/interruption scenario on a phone.

## TestFlight release

Build 151 shares `NativeMediaViewerStyle`, `ViewerDateTitle`, `PhotoZoomScrollView`
and `PhotoFilmstrip` between Library and server viewers. Captured dates accept
fractional timestamps, keeping the same date/time pill rather than falling back
to filenames. Move/copy destination sheets use the shared themed page, cards,
search field and folder/album covers.

Build 150 uses the system AVKit player and enables Audio/AirPlay background
playback. Photos compositions are rendered to temporary H.264 MP4 files before
handoff; unsupported external playback retries once with a rendered movie.
Temporary movies are removed when their viewer closes. Selection actions use
one top-level menu, retain Share with people, and remove Archive, Rotate and
the duplicate original-sharing entry. Favorites and folder/album move/copy
requests have end-to-end fixture coverage. Physical TV playback needs a retest.

Build 143 aligns Devices and Places with the gallery: shared thumbnail cards,
compact list rows, themed empty covers, and the same grid/list preference as
folders and sharing. Places adds a muted search field and native map pins that
open their photo galleries. Native viewer action toolbars retain a compact video
bar, AirPlay, and ten-second seeking. Browse contains Folders, Favorites, Devices, Places and
Sharing. Folders and shared collections use the same thumbnail grid/list setting
and small section titles; floating dates stay over the photo area. Search covers
media and app collections without mode tabs. People & Pets places its muted
search field below the heading, followed by native icon filter buttons. Compact
layouts let those filters fill the row, and native Add buttons use the cyan accent.

Version/build live in `project.yml`. Increase the build number before uploading.
Generate the project, test, commit and push the exact source, archive, then export
with the certificate matching the provisioning profile. Never store signing
secrets in the repository. `yarn release:ios` uses Xcode-managed signing and
`APP_STORE_CONNECT_API_KEY_JSON` (a fastlane key file); an existing manual signing
setup can supply `IMADEO_EXPORT_OPTIONS_PLIST`. The upload waits for Apple build
processing. A started upload or a successful local archive is not a release.

Before distributing, verify bundle/version/build, exact source SHA, signature,
absence of Expo/React Native frameworks and JavaScript, and Apple processing
without validation errors. This native beta changes no server schema. If login,
backup integrity or private-media access regresses, stop distributing this build
and select the previous validated TestFlight build (currently 1.1.0 (142)) while investigating.

### Photos-style viewer chrome

Local and server viewers use a centered date/time glass pill, separate back and
menu circles, a compact thumbnail scrubber, and separate Share / tools / Trash
glass groups at the safe bottom edge. On iOS 26+ these are real `UIGlassEffect`,
`UIButton.Configuration.glass` and SwiftUI `glassEffect` controls; earlier iOS
versions use the native material fallback. Selection in the scrubber indicates
the current photo, without the Library's multi-select checkmark. Existing backup,
sharing, metadata, album/folder, privacy and deletion actions remain accessible.
Single tap fades the chrome away; double tap zooms.
`PhotoZoomScrollView` sizes the image on layout, including pager transitions,
rotation and the expanded canvas. The viewer UI test checks local/server action
placement, rendered image bounds, menu access and hiding/restoring chrome.

The Library and server timelines enter selection by holding a photo; Done appears only while selecting.
Selection mode shows an empty or checked circle on every photo and keeps bulk
backup, sharing and deletion available. Full-width date headings are replaced by
a floating glass date badge: hidden at the initial scroll position, persistent
when scrolled away, and updated from the row at the top. In selection mode the
badge selects/deselects that day's photos without opening the viewer.

### Stable grids, scrubbing and video exit

Timelines now pack photos continuously across dates. Day membership remains
available to the floating badge for selection, without creating partial rows.
The Library's selection action explicitly reads `Back up (N)` and the UI test
verifies that exactly the chosen two assets reach the fixture server.

Both viewers use `PhotoFilmstrip`, a virtualized UIKit collection with fixed
thumbnail slots, cancellable image requests and native scroll physics. Selection
updates the border without reloading the row or changing its geometry. User
scrolling owns its offset; parent layouts and metadata updates cannot recenter
it. Scrubbing coalesces previews to the latest index, and pager transitions keep
only the latest requested destination. Remote page requests are coalesced too.
Glass action groups are retained between photos rather than reconstructed.
The media canvas remains fixed when controls fade in or out.

Video uses `NativeInlineVideoController` as a containing controller for Apple's
AVPlayerViewController. AVKit owns play/pause, seeking, time, volume, AirPlay and
full-screen transitions. Its bounds stay outside the app header and filmstrip so
the viewer exit remains reachable. Entering full screen keeps the player alive
and does not pause it when the inline presenting view disappears.

Settings and Account follow Triplogy's scrollable section-card composition:
12-point page padding and inner gaps, 16-point card gaps/padding, fixed icon
frames and full-width account actions. `SettingsPage`, `SettingsCard` and shared
row/action components consume Imadeo's existing palette and radius tokens.

### Collection and server controls (build 134)

Folders open directly onto their photos, with child folders and albums above
the same scrolling grid. Container covers resolve the first photo when no
explicit cover exists; cards keep a fixed size and photo list rows use bounded
48-point thumbnails. Folder-card layout is independent of photo grid/list.
Archived, Devices and Favorites use compact shortcuts; menus expose named
actions and symbols. Library headers and section bars reserve additional space.

Video taps hide and restore both player controls and viewer chrome without
changing the canvas. New subjects use a Name field and Person/Pet picker.
Manage Servers exposes an Edit pencil beside each saved server. Simulator
regressions cover saving server edits, typed subject creation, direct folder
and album media, equal cards, compact rows, and local/remote video chrome.

### Mobile layout refinement (build 137)

Page titles share a leading, 30-point bold treatment across native UIKit and
SwiftUI screens. Library uses a grid without a view-mode or selection menu item.
Search is the second main tab; mode/kind filters precede their search fields.
Subject creation and search indexing counts are hidden. Connection failures use
a themed card with a connection icon, explanation and retry button. Both photo
viewers fit media above the bottom controls and align shorter images downward;
chrome visibility does not move the photo.

Build 153 adds an AirPlay action to local and server photo sharing. It creates a
fit-preserving H.264 still/slideshow stream (ten seconds per image, looping) and
uses AVKit with a persistent native video-device picker. It leaves originals
unchanged and removes the temporary stream on dismissal. Library video playback
now materializes every Photos source as a validated H.264/AAC MP4 before creating
the player, including sources Photos reports as AirPlay-compatible. Actual TV
playback still needs physical receiver verification.

Build 154 extends the share-sheet AirPlay action to local and server movie files.
The action owns source copies until dismissal, prepares H.264/AAC player items,
keeps the native TV picker visible, and shows AVKit playback controls for videos.
Starting this AirPlay player pauses the underlying viewer to avoid two competing
players. Photo sharing retains its existing slideshow presentation.

Build 155 prepares a separate H.264/AAC casting copy at no more than 30 fps,
with source-track timing disabled. A temporary, single-file Wi-Fi HTTP endpoint
provides byte-range delivery to the receiver; an unguessable path restricts the
endpoint and it closes with the player. A physical-device comparison confirmed
the same exported bytes failed as a file URL and played over HTTP. The iPhone-only
stream and explicit Stop AirPlay control were then verified on the physical TV.
Phone viewing retains the original Photos player item, resolution, frame rate
and edits. Library and server viewers offer an AirPlay action that prepares the
compatible player before presenting the TV picker. Server originals download
before preparation rather than exporting directly from an authenticated stream.

Gallery selection reuses the existing Browse heading and reserves the same title
height in standalone galleries, preventing grid shifts. Locked Folder and the
lock-action prompt share themed password cards. Video controls reserve the
filmstrip area, including side-toolbar layouts. Debug-only route/item diagnostics
are available for physical-device failure reproduction.
