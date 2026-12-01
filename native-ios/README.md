# Native iOS migration

## Scope and release boundary

The first increment is a UIKit/PhotoKit Library and viewer prototype, reachable
alongside the existing iOS client. It is not a feature-complete replacement.
The existing five tabs and every existing action remain available. Do not replace
the production application root or remove Expo/React Native until the parity
checklist below is implemented and independently verified.

The reusable native implementation lives in
`mobile/modules/imadeo-browse-tabs/ios/NativeLibrary`. It imports UIKit,
PhotoKit, AVKit and Foundation only. Expo is confined to a presentation adapter:
no React view is involved in photo layout, scrolling, zooming or paging.
The adapter delegates backup to the current authenticated backup engine so the
prototype does not introduce a competing token store, upload log or exclusion
cache. This bridge is temporary; it is not the final native-client architecture.

## Architecture

- UIKit owns navigation controllers, system toolbar placement and safe areas.
- UICollectionView owns the device grid and filmstrip; PhotoKit fetch results
  hold metadata, and cancellable image requests decode visible cells only.
- UIPageViewController keeps current/adjacent pages, UIScrollView owns image zoom,
  and AVPlayerViewController owns video playback and controls.
- Library data loads without contacting the server. Read/write and limited
  PhotoKit authorization are handled explicitly, including Settings recovery.
- A host protocol owns backup, uploaded/excluded identities and existing-tab
  navigation. The prototype presents preparing, success, network holds,
  per-item errors and cancellation in its own native interface.
- Theme values are generated from `mobile/src/theme.ts`; do not invent colors.
- The eventual standalone client must use a single serialized Keychain session
  store, durable refresh request IDs, streaming URLSession uploads and the same
  server/account/device scoping as the current client. No cookies, WebViews or
  separate account identities are introduced by this prototype.

## Feature parity checklist

Every item below is retained in the current application. A native replacement
must verify each one before becoming the default. “Retained” does not mean
“ported.” This checklist is a release gate, not a claim of completed migration.

| Area | Behaviors to preserve | Native replacement gate |
| --- | --- | --- |
| Startup | Offline local Library; persisted login; no network splash gate | Pending full-client validation |
| Connections | Multiple named servers; add/edit/remove/select; LAN/public routes; SSID and discovery; recovery | Pending |
| Authentication | Registration policy and first administrator; password sign-in; serialized rotating tokens; durable retry ID; server-bound credentials; sign-out; revoked-session handling | Pending |
| Device security | Face ID/Touch ID opt-in; lock on background; password fallback; no stale unlock after account switch | Pending |
| Local Library | Photos/videos; full and limited access; metadata pagination beyond 22,680 items; date/name/type and ascending/descending; grid/list; day/multiple selection; live changes; Trash exclusions | Prototype verification required |
| Local viewer | Correct selected item; swipe; pinch/double-tap zoom; native video controls; autoplay preference; stable fold/rotation anchor; filmstrip; close; share originals; details | Prototype verification required |
| Backup | Manual/all/selected/single-item; foreground/background; server reconciliation; checksums; original filenames/MIME/dates; stream large videos; iCloud originals; cancellation; durable progress; retry 401; failure reasons; Wi-Fi/photo/video cellular policy | Existing engine retained; native engine pending |
| Backup deletion | Known server Trash stays excluded; explicit restore; reinstall/account/server isolation; no false “safe” marking | Existing engine retained; native engine pending |
| Phone deletion | OS confirmation; backed-up warning distinction; incremental removal; retain server copy | Prototype verification required |
| Browse | Timeline/folders/albums/devices/sharing; folder hierarchy; date/name/type sort and order; grid/list; pagination; selection | Pending |
| Favorites | Entry exists with no albums; owner/device favorites; return refresh; ordering and paging | Pending |
| Containers | Create/rename/move/delete folders and albums; move/copy media; root destination; server error details | Pending |
| Server viewer | Authenticated preview/original fallback; visible errors/retry; paging/zoom/video/filmstrip; export; favorite/archive/rotate/rename/lock/trash; metadata | Pending |
| Search/places | Text/semantic search; media/date filters; subjects; city/place maps; indexing status | Pending |
| People & pets | Kind filters; named/unnamed; subject gallery; rename/create/assign/reassign; face selections; status | Pending |
| Sharing | Received assets/albums/folders; share to users; access roles; export/share sheet | Pending |
| Locked | Vault status/setup/unlock/lock; protected folders/albums/media; expiry/relock; never leak through ordinary lists | Pending |
| Devices | Per-device libraries; counts; safe device removal cancels and waits for upload | Pending |
| Account | Identity/quota/storage; password/profile actions; sign-out; deletion preview, successor/lockout/password checks, grace receipt | Pending |
| Preferences | System/light/dark; grid/list; autoplay; photo/video cellular; automatic backup; biometric lock; persistence | Pending |
| Accessibility | VoiceOver labels and state; Dynamic Type; Reduce Motion; limited Photos; all buttons within safe areas | Pending device verification |
| Form factors | Regular iPhone; Duo folded/unfolded; landscape; iPad; resize with current photo retained | Pending device verification |
| Release | Automated tests and exact signed artifact; TestFlight upload reaches Apple processing; no replacement until all rows pass | Required on every release |

## Verification

Run the native package tests and build the iOS simulator target. Verify native
interaction on regular iPhone and Duo, including an active system status/call
cluster. Test with more than 22,680 photos and both limited/full authorization.
Verify backup success, failure, cellular hold and cancellation while the photo
viewer remains open. Simulator layout is not evidence of physical-device FPS.

The reported React Native backup no-op and viewer/status-column overlap remain
open until the prototype/current-client fix is tested; a rewrite by itself does
not establish their cause or fix them.

## Run the prototype

```sh
node scripts/generate-native-theme.mjs --check
swift test --package-path mobile/modules/imadeo-browse-tabs
xcodegen generate --spec native-ios/project.yml
xcodebuild -project native-ios/ImadeoNativePrototype.xcodeproj \
  -scheme ImadeoNativePrototype -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max' test
```

The standalone target has no React Native or Expo dependency. Its backup host
is an explicitly labeled test fixture and does not access production accounts.
For real backup, use **Settings → Preview → Native photo Library** in the
integrated TestFlight app. That entry uses the current server/session and backup
engine, with cancellation and network-policy feedback, and can be closed to
return to all existing application features.

The existing viewer also receives two direct fixes in this increment: its action
rail stays inside the safe content area, and starting a single-photo backup opens
a status sheet above the photo. It reports preflight errors and network-policy
holds rather than hiding them under the viewer. The underlying cause of the
reported backup failure on the user's device is not yet established.

## Initial validation

- 254 mobile regression/adapter tests passed; TypeScript passed.
- Three native model tests passed.
- Standalone UIKit app compiled without React Native/Expo dependencies.
- Native UI tests passed on iPhone 18 Pro Max and Duo simulators: open grid,
  open selected photo, start backup, show offline failure, show network hold.
- Integrated production-configuration iOS simulator build passed, including the
  Expo presentation adapter and embedded JavaScript bundle.
- Theme generation check passed against the current light/dark mobile tokens.

These checks do not establish complete native feature parity, real NAS upload
success from this new interface, a 22,680-item native-device benchmark, active
call-overlay coverage, or physical-device animation performance. Those remain
explicit gates before a full native replacement.

The integrated preview shields its window when inactive and closes on background
before returning to the existing biometric gate. Its adapter cancels only a
backup it owns, removes subscriptions on closure, and cannot cancel a different
foreground/background run that started during route discovery. The background
dismissal is covered by an adapter regression test.
