# Shipping Nudge

What is done, what is left, and the things that will bite you if you skip
them. Written 13 December 2026.

## The two that would have hurt

**The black screen was the launch screen.** The project generated an empty
`UILaunchScreen`, which resolves to `systemBackground` — black on a phone in
dark mode — while every screen the app draws is paper. So a cold start showed
a black rectangle until the first frame arrived, and held it for as long as
the launch took. `UIUserInterfaceStyle = Light` and a named launch colour fix
it. The same key was also an App Store rejection waiting to happen
(ITMS-90778).

**APNs would have broken on the first TestFlight build.** A device token only
works against the environment that issued it, and the two are
indistinguishable by inspection. The server picked one host from a single
`APNS_ENV` variable. Shipping would have sent production tokens to the sandbox
host, received `BadDeviceToken`, and — because that is exactly how Apple
reports a token that is dead — deleted them. Every phone that installed from
TestFlight would have silently unsubscribed itself, and flipping the variable
the other way would have done the same to every development build.

The environment now travels with the token: the app reports which kind it
registered, the `apns_tokens` row stores it, and each send picks its own Apple
host. Both work against one deployment. **There is no longer an `APNS_ENV`
variable** — the one in Railway is now ignored and can be deleted.

## Done

| | |
|---|---|
| Launch screen | paper, in both appearances, never black |
| App icon | paper colourway, matching the app it opens |
| Accent colour | was amber from two rebrands ago; now the brand red |
| APNs | per-token environment, dev and TestFlight at once |
| Zero-option questions | were arriving with no buttons and no reply field |
| Notification permission | asked after you have a team, not on the welcome screen |
| Notifications declined | now says so in the inbox, with a route to Settings |
| Network failure | shows the error screen instead of inventing demo questions |
| Lock-screen reply on cold launch | no longer dropped before credentials load |
| Invite / pairing codes | redrawn until unused |
| Unknown `/api` paths | 404 JSON instead of the web app's HTML |
| Privacy manifest | `PrivacyInfo.xcprivacy`, required for submission |
| Version | 1.0, read from the bundle |
| Minimum iOS | 26 → 17 |
| Dynamic Type | every size scales; display type capped; rows reflow |
| Smart punctuation | answers reach the agent as ASCII, not curly quotes |
| Server | deployed 25 Dec; per-token APNs live in production |
| Screenshots | five at 1206x2622, in `docs/screenshots/1206x2622/` |
| MCP package | `agent-nudge@0.2.0` on npm, 26 Dec |
| Pairing code | renews itself before it dies, and the countdown ticks |
| Root URL | a page about Nudge, not the pre-rebrand PWA |
| `APNS_ENV` | deleted from Railway, 26 Dec; nothing reads it |
| Archive | 1.0 (build 1), exported store-signed, 26 Dec |
| Time-sensitive | entitlement added; notifications now buzz through Focus |
| Lock-screen panel | `UserNotificationsUI` linked; the options finally draw |
| Answered notifications | clear themselves, from the panel and from the app |
| Pairing screen | no longer evicts an already-paired team after 3s |
| Account deletion | in the app, as 5.1.1(v) requires; history kept, name removed |

### Dynamic Type, specifically

The app used to ignore the reader's text size completely — every font was
`fixedSize:` or a bare `.system(size:)`, both of which opt out, and around
twenty rows were pinned to exact heights. Set the slider to the largest
accessibility size and the screen did not move a pixel.

It now scales:

- `Font2.heading` and `Font2.body` build Archivo `relativeTo:` the nearest
  text style. `Font2.mono` scales a monospaced `UIFont` through
  `UIFontMetrics`, because SwiftUI has no `.system(size:relativeTo:)`.
- Display type is capped at `.xxLarge` via `.displayType()` — the 40pt
  headlines and the NUDGE wordmark. Everything you have to *read* — the
  question, the options, the status line, the routing order — is uncapped.
  Codes that must stay on one line beside a button pass `max:` to `mono`.
- Fixed heights became minimums with padding inside them, and fixed widths
  became `@ScaledMetric`, clamped where they sit beside something that needs
  the rest of the row.
- Four rows reflow from a row into a column at accessibility sizes: the inbox
  header, the question card's agent line, the routing sheet's header and its
  stop rows, and the working-hours steppers. Without that, "History" wrapped
  mid-word, the profile sheet ran off the side of the screen, and "Priya
  Raman" came out one letter per line.

At the default text size the result is pixel-identical to the build before
the change — verified by screenshotting the welcome screen from both builds
and diffing: zero differing pixels below the status bar.

### Smart punctuation, specifically

The keyboard rewrites what people type. Measured on a device, typing

    Hold -- run 'check --force' and grep "crash rate" first...

put this in the field:

    Hold — run ‘check —force’ and grip “crash rate” first…

Four separate corruptions, and the agent got all of them: curly quotes, an
ellipsis, `--force` turned into `—force`, and autocorrect changing **grep** to
**grip**. Any of those breaks a command; the last one breaks it silently and
plausibly.

Two fixes, because there are two causes:

- `PlainText.forAgent` maps the substituted characters back to the ASCII that
  was typed, and runs inside `PagerAPI.answer` — the single point every answer
  passes through, the lock-screen reply included. That one matters most and is
  the one place no text-field setting can reach, because the lock screen's
  field belongs to iOS.
- The in-app reply field sets `.autocorrectionDisabled()`. Answers here are
  full of words no dictionary has.

The dashes are a judgement call: somebody who meant an em dash now gets `--`.
That is the right way round for this app — a `--` in a sentence is slightly
ugly, while `—force` is a broken command.

Verified end to end on the simulator: the same input now arrives at the server
byte-for-byte as typed, pure ASCII.

### The minimum-iOS change, specifically

This was 26.0, which means only phones updated in the last few months could
install it. It builds clean at 17.0 — nothing in the codebase needs anything
newer than `@Observable`, which is the real floor. That takes it from a
handful of phones to roughly every iPhone since the XS.

**It is compile-verified, not run-verified.** Only the iOS 26.5 simulator
runtime is installed on this Mac, so nothing below 26 has actually been
rendered. The risk is cosmetic — the app draws its own everything and uses
almost no system chrome — but before submitting, install an older runtime
(Xcode → Settings → Components) and look at it on iOS 17 or 18.

To revert: set `IPHONEOS_DEPLOYMENT_TARGET` back to `26.0` in both targets.

## Left to do

### 0. Account deletion — done, 26 December

Guideline 5.1.1(v) requires it of anything that creates an account, and Nudge
creates one the moment you type a name. There was no way to remove it — not
in the app, not through the API.

**What happens now.** `DELETE /api/devices/:id` removes the person, their
phone, their push tokens, their pairing codes and their routing settings.
Questions they answered stay with the team, with the name stripped: nothing
anonymises them explicitly, it falls out of the shape of the data, because
`answered_by_user_id` carries no foreign key and `userName()` resolves a
missing user to `null`. The question, the answer and how long it took remain.
When the last member leaves, the team goes with them and its questions by
cascade — nobody is left who could read them, and a team with a live agent
token and no members is worse than no team.

**The schema had to change first.** `questions.device_id` was `NOT NULL ...
ON DELETE CASCADE`, left from when a device was the unit of identity. Deleting
a phone therefore deleted the questions it had created, which is exactly the
history this was meant to preserve. Nothing reads questions by device — the
inbox and the history both read by `team_id` — so the column is now nullable
and `ON DELETE SET NULL`. SQLite cannot alter a foreign key in place, so
`db.ts` rebuilds the table once, guarded by reading the live constraint rather
than a version number, and the base `CREATE TABLE` was brought to the same
shape so a fresh database never creates-then-rebuilds.

**Order matters in the app.** The server is called first and the Keychain is
cleared only after it confirms. The other way round would leave an account
nobody can reach — still named, still being paged, with no way back in to
delete it. This is not theoretical: the first run against production returned
404, because the endpoint was not deployed yet, and the app correctly kept the
credentials and stayed put.

#### The push environment was guessed from the build type

Found by breaking it. Installing a **Release** build onto the test iPhone
killed its notifications, and the cause was one `#if DEBUG` in `PagerAPI`:

```swift
#if DEBUG
let environment = "sandbox"
#else
let environment = "production"
#endif
```

That is a fact about how the app was *built* standing in for a fact about how
it was *signed*. A Release build signed with a development certificate gets a
**sandbox** token from Apple and reported itself as **production**. The server
sent that token to Apple's production gateway, Apple answered `BadDeviceToken`,
and `tokenIsDead` pruned the row — exactly the failure `apns.ts` had warned
about in a comment since the beginning. The phone was then unreachable with
nothing to see: questions came back `delivered: 0` and simply did not arrive.

`ApnsEnvironment.current` now reads `aps-environment` out of
`embedded.mobileprovision`, which is in the bundle in every configuration,
App Store builds included, and says what Apple actually issued:

| build | profile | `aps-environment` |
|---|---|---|
| Debug, development-signed | `iOS Team Provisioning Profile` | `development` |
| Release, development-signed | `iOS Team Provisioning Profile` | `development` |
| the store archive | `iOS Team Store Provisioning Profile` | `production` |

`#if DEBUG` survives only as the fallback for a profile that cannot be read.
It is a worse answer than the profile, but it is the answer this gave before,
so falling back to it cannot make anything worse than it already was.

The store build was never affected: built Release *and* signed for
distribution, so the guess and the truth agreed.

Checked on the device, as an A/B on the configuration that was broken:

| build | reported | result |
|---|---|---|
| before the fix, Release dev-signed | `production` | `delivered: 0`, push address pruned, silence |
| after the fix, Release dev-signed | `sandbox` | `delivered: 1`, buzzed on a locked phone |

The server logs from the failing send had already scrolled past by the time it
was diagnosed, so Apple's `BadDeviceToken` line was never actually read. The
mechanism fits every other piece of evidence — the mismatch, the vanished row,
`delivered: 0`, and the A/B above — but that one line is inference, not
something seen.

### What was checked

Fourteen checks against a real database, plus the flow on the simulator:

| | |
|---|---|
| History shows a name before deleting | `Alice` |
| The question still exists afterwards | yes |
| Its answer is still there | `Yes` |
| The name | `null` |
| Deleted device can still authenticate | no — 401 |
| Team survives while a member remains | yes |
| Solo team deleted with its last member | yes |
| That team's agent token | dead — 401 |
| Delete with a wrong device secret | refused, account untouched |
| Legacy database migrates | question, answer and indexes intact |
| App flow end to end | returns to welcome; server rows all zero |

### 1. Deploy the server — redeployed twice on 26 December

Account deletion and the hardening above went out together, then the
dependency bump. The migration that reshapes `questions.device_id` ran
against the real database on the first of those. Before it did, the volume
was copied out whole — the main `.db` file was only 4 kB with a 1.4 MB
unflushed write-ahead log beside it, so copying the `.db` alone would have
captured almost nothing. The copy was restored locally and checked
(`integrity_check` ok, 9 teams / 11 users / 12 questions) before anything was
deployed, and the migration was rehearsed against it. Production afterwards:
same counts, `device_id` now `SET NULL`, integrity ok, zero padded names.

Backup: `~/.nudge/backups/raw-20261226-200655.b64` — base64 of a tarball of
all three volume files. Outside the repo; it holds real user data.

### 1a. Deploy the server — done, 25 December

Deployment `ad499718`, online and serving. Confirmed from outside rather
than taken on trust:

| probe | before | after |
|---|---|---|
| `POST /api/devices/test/apns-token` | `200`, the web app's HTML | `401 {"error":"unauthorized"}` — the route exists |
| any unknown `/api` path | `200`, the web app's HTML | `404 {"error":"not found"}` |
| `/api/health` | `{"ok":true}` | `{"ok":true}` |

The volume came through untouched, so no team or history was lost.

**One thing still worth doing:** `APNS_ENV` is still set in Railway and is
now ignored — the environment travels with each token instead. Delete it so
nobody later believes it does something.

### 2. The lock screen — tested on hardware, 26 December

Tested at last on an iPhone 16 Pro Max, against production. It did not work.
**Four bugs, all of which would have shipped**, and three of which no build,
test or review would ever have caught, because not one of them produces an
error, a warning, a crash or a single line of log output.

**Notifications never buzzed.** `dispatch.ts` sends every question as
`interruption-level: time-sensitive` — the whole promise of the product, a
blocked agent reaching you through Focus and Do Not Disturb. But an app must
*declare* that it may do this, and `Pager.entitlements` did not. iOS does not
reject the push or complain; it silently demotes the notification to an
ordinary one. Questions arrived in silence and waited to be noticed, which is
the one thing Nudge exists not to do. Fixed by adding
`com.apple.developer.usernotifications.time-sensitive`. Apple's provisioning
granted the capability without any portal work.

**The panel drew nothing.** Long-pressing a notification opened an empty box.
`NudgeContent` never linked `UserNotificationsUI.framework` — the framework
that defines `UNNotificationContentExtension`, the protocol the extension's
whole existence rests on. The file imports the module, so it compiles
perfectly; Swift's autolinking simply never emitted the load command, and
nothing checks. The result is an extension iOS will not register at all:

| | |
|---|---|
| Before | no `Loaded extension` line for `com.chitrakshmalik.nudge.content` |
| After | `Loaded extension com.chitrakshmalik.nudge.content for categories [ PAGER_QUESTION, PAGER_1, PAGER_2 ]` |

That line comes from SpringBoard's own log and is the thing to check if this
ever regresses — `otool -L` on the `.appex` is the other. **This was missing
from the Release build too**, so it was never a debug-only artifact; the first
theory, that Xcode's debug-dylib split was hiding the principal class, was
wrong and was abandoned when the release binary turned out to contain the
class perfectly well.

A detail worth keeping: the panel is built when the notification is
*expanded*, not when it arrives. Installing the fixed extension repaired
notifications already sitting on the phone — the same notification that had
been blank twelve minutes earlier drew both options. Same payload, same
notification, only the binary changed, which is as clean a proof of cause as
this kind of bug allows.

**Answered questions stayed on the lock screen.** The panel asked iOS to
remove the notification by *question id* — an identifier that means something
to the server and nothing to iOS, which files each delivered notification
under an identifier APNs assigns on arrival. The call matched nothing and
failed silently. Fixed by keeping `notification.request.identifier`.

**And answering in the app cleared nothing at all** — that code did not exist.
Answer a question on the card, lock the phone, and it was still on the lock
screen asking, with buttons that would answer a closed question.
`PushService.clearDelivered(questionId:)` now searches the delivered list for
notifications carrying that question and removes them by their real
identifiers; both answer paths call it, including the escalation case where
the question has moved to someone else.

#### The verification record

Every line below was observed on the physical phone against production, not
inferred:

| | |
|---|---|
| Buzzed through a locked phone | yes, marked TIME SENSITIVE |
| Panel showed the question | yes |
| Panel showed the real option titles | yes |
| Tapping an option sent the answer | server: `status: answered`, `answer: Hold` |
| Notification cleared after answering there | yes |
| Answering in the app cleared it too | yes, server: `answer: Expand now` |

#### Why the simulator could not finish the job

It reproduced the blank panel and proved the fix at the log level, but it
could not show the panel: its lock screen ignores taps with no Face ID
enrolled, and banners dismiss faster than a synthesised long-press lands.
SpringBoard also caches the extension list at launch — after installing a
fixed build it kept serving the old answer until
`launchctl stop com.apple.SpringBoard`. A real device picked the new extension
up on install, with no restart.

### 3. The archive — done, 26 December

`xcodebuild archive` does not hang after all. The thirteen-minute stall was a
login-keychain authorization dialog that nobody was watching for; with someone
at the screen to clear it, the headless build runs clean and needs no GUI.

Rebuilt on 26 December at 20.25, after account deletion and the countdown
fix, because the earlier archives predate both. **Use the 20.25 one** — the
three before it in that folder are stale.

| | |
|---|---|
| Archive | `~/Library/Developer/Xcode/Archives/2026-12-26/Nudge 2026-12-26 20.25.xcarchive` |
| Uploadable build | `build/Nudge-1.0-build1.ipa` — 1,033 kB, gitignored |
| Version | 1.0 (build 1), minimum iOS 17.0 |

Verified inside the exported `.ipa` rather than assumed from the build log:

| check | result |
|---|---|
| App signed | `Apple Distribution: Chitraksh Malik (QP26WL6GCC)` |
| Extension signed | same identity |
| `aps-environment` | `production` |
| Time-sensitive entitlement | present |
| `UserNotificationsUI` linked into the appex | yes — the bug that blanked the panel |
| Profile | `iOS Team Store Provisioning Profile: com.chitrakshmalik.nudge` |
| `codesign --verify --deep --strict` | valid |
| Delete screen compiled in | `"Delete your account?"`, `"cannot be undone"` found |
| Countdown fix compiled in | `"the agent has stopped waiting"` found |
| dSYMs | 2 |

Two strings looked missing at first — `"Delete account"` (14 bytes) and
`"Deleting…"` (11 bytes). Swift stores strings of 15 UTF-8 bytes or fewer
inline in code rather than in `__cstring`, so `strings` cannot see them; every
literal that was found is over that length and every one that was not is
under it. Worth writing down, because "the button label is missing from the
binary" is an alarming thing to read and a wrong thing to conclude.

**If App Store Connect rejects the upload** saying build 1 already exists,
nothing was uploaded before, so it will not — but if it does, bump
`CURRENT_PROJECT_VERSION` to 2 and archive again. The version itself stays 1.0.

**The archive is signed `Apple Development` and carries `aps-environment:
development`. That is not a defect, and it is worth knowing why before it
causes a panic.** Distribution signing happens at *export*, not at archive
time. `xcodebuild -exportArchive` with `method: app-store-connect` re-signs
the app *and* the extension as `Apple Distribution: Chitraksh Malik
(QP26WL6GCC)`, embeds an `iOS Team Store Provisioning Profile`, and rewrites
`aps-environment` to `production`. All three were verified on the exported
`.ipa` itself rather than inferred from the archive — including that
`NudgeContent.appex` is distribution-signed too, which matters because an
unsigned or mis-signed extension is rejected at upload rather than at build.

`-allowProvisioningUpdates` created the distribution certificate. It is
cloud-managed, so it does *not* appear in `security find-identity`, which
still lists only the development certificate. Do not read that absence as a
missing certificate — check the signature on the `.ipa`.

### 4. Screenshots — done

Five at 6.9" (1320×2868), shot on the iPhone 17 Pro Max simulator against a
seeded three-timezone team, in `docs/screenshots/6.9/`:

| | |
|---|---|
| `1-question.png` | a question card with two options |
| `2-routing.png` | "Who's been asked", the escalation order |
| `3-history.png` | five answered questions, with who and how fast |
| `4-profile.png` | working hours, expertise, invite code |
| `5-empty.png` | the empty inbox |

The 6.3" set in `docs/screenshots/` is from 11 December and predates the icon,
accent and Dynamic Type work — reshoot or delete it rather than submitting it.

### Apple retired the 6.9" screenshot size — 27 December

The five screenshots at 1320x2868 were rejected on upload, all three that
got as far as a response saying `File dimensions are invalid`. App Store
Connect no longer has a 6.9" slot at all. The one required iPhone slot is
now "iPhone with Dynamic Island (medium display)", and it takes exactly
2556x1179, 1179x2556, 2622x1206 or 1206x2622. Nothing else.

Re-shot at 1206x2622 on the iPhone 17 Pro simulator, whose screen is that
size to the pixel, against a team seeded by `server/scripts/seed-demo-team.js`
on a throwaway local server. They live in `docs/screenshots/1206x2622/`.
Apple confirmed on upload that it will scale this one set to every other
iPhone size, so there is no second set to keep in step.

The 6.9" set is kept only as a record of what was shot; it cannot be
submitted. Do not spend time reshooting the older sizes.

Two things worth knowing before reshooting:

| | |
|---|---|
| Resolution | `xcrun simctl io <udid> screenshot` gives native pixels; the simulator MCP's own screenshot gives points (721x1568), which is not submittable |
| Demo data | the seed script's `--ask` leaves questions pending; answering them all with one canned string puts answers against questions that never offered them, which reads as obviously fake in the History screenshot |

### 5. Publish the npm package — done, 26 December

`agent-nudge@0.2.0` is on npm. Verified past the registry: a clean-project
install pulls 0.2.0, and `dist/cli.js` completes an MCP handshake reporting
`serverInfo.name: nudge`, `version: 0.2.0`.

Note that the registry metadata and the CDN tarball propagate at different
speeds — roughly three minutes and seven. A `404` on the tarball shortly after
a successful `PUT 202` is propagation, not a failed publish. Check
`~/.npm/_logs/` before republishing, and pass `--prefer-online` to defeat the
stale local packument cache.

### 6. App Store Connect

- Screenshots at 6.9" (1320×2868)
- Description, keywords, support URL
- Privacy labels — these must match `PrivacyInfo.xcprivacy`: name, device
  identifier, and the questions and answers, all linked to the user, none
  used for tracking
- The bundle ID is `com.chitrakshmalik.nudge` and cannot be changed after the
  first submission

### The pairing code, specifically

A pairing code is good for ten minutes (`PAIRING_TTL_MS`), and `/api/pair`
enforces it: past the deadline it answers `{"error":"invalid or expired
code"}`. The screen fetched one code when it opened and then never touched it
again, so the countdown froze at whatever it said on arrival and the code
itself quietly stopped working. The only way out was to leave the screen and
come back, which nobody would guess.

This is the screen somebody sits on while they go and find their terminal, so
it was reliably reachable — and an App Store reviewer who pauses on it hits
the same wall, where "could not complete setup" is how a submission gets
rejected.

Three changes:

| | |
|---|---|
| `PairingCode` | `secondsRemaining(at:)`, `isExpired(at:)`, `isDying(at:)` replace an `expiresInMinutes` that was floored at 1, so it could never reach zero and said "1 minutes" |
| `AppModel.pollPairing` | the existing 3-second poll now replaces the code once it has 20 seconds or less left; `resumeFromForeground` checks immediately, since most codes die while the app is away |
| `PairingView` | a `TimelineView` ticks the countdown, switching to seconds under a minute, and says "New code — the last one expired" for six seconds after a swap. Copying resets too: whatever is on the clipboard now carries a code the server will refuse |

Renewal invalidates the old code, so it never runs while one is comfortably
alive — only once it is about to stop working anyway. Somebody typing a code
with ten seconds left was going to fail either way.

Verified on the simulator against a local server with the TTL shortened to 75
seconds (in the build output only, never in `server/src`): the countdown ran
`1 minute` → `46s`, the code swapped itself twice unattended, and backgrounding
the app for 95 seconds — long enough that `curl` confirmed the server refused
the code on screen — then returning showed a fresh code and the note. The
renewed code paired successfully and the app moved to the inbox.

### The root URL, specifically

`server/src/index.ts` served `web/` at `/`, with a catch-all that returned its
`index.html` for every unmatched path. That is the pre-rebrand PWA: a second,
parallel client that can create teams and pair agents against the same API,
holding its own credentials in IndexedDB, in the dark-and-amber design the app
stopped using two rebrands ago.

It now serves `site/` — one page about Nudge, in the app's own paper, ink and
accent, set in Archivo subset to 10.7 kB a face from the TTFs already in the
repo under the OFL. It says plainly that the iPhone app is not on the App
Store yet, because pairing needs it.

The catch-all is gone too: the site is one page, so a wrong path gets a plain
404 rather than the front page dressed as a success. `/app.js`, `/sw.js`,
`/manifest.json` and the old icons all 404 now — which also means the old
service worker unregisters itself the next time a browser that has it checks
for an update.

`web/` is untouched on disk, and pointing the server back at it is one line.

## Known, not fixed

- **`web/` is still in the repo, unserved.** The old PWA's files, icons and
  service worker are all still there. Nothing routes to them now, so they are
  dead weight rather than a hazard — but deleting them is a decision nobody
  has made yet.
- **The rate limiter is per-process and in memory.** `railway.json` pins the
  service to `numReplicas: 1`, which is what makes that correct. A second
  replica would silently give each its own counters and multiply every limit
  by the replica count. If this ever scales out, the limiter has to be
  replaced with a shared store, not tuned.
- **`X-Real-IP` is trusted, and measurement says that is safe.** Railway's
  docs name it as the client-IP header but do not say whether a value the
  caller sends is overwritten, so it was tested against production on
  26 December rather than assumed:

  | Probe | Result | Means |
  |---|---|---|
  | 11 pair attempts, 11 different forged `X-Real-IP` | 429 on the 11th | the forged value did not split the buckets |
  | one attempt, forged `X-Forwarded-For`, no `X-Real-IP` | 429 | it did not fall through to the forgeable header |
  | one attempt, forged `X-Real-IP` | 429 | same bucket as unforged traffic |
  | one attempt from **inside the container** (a genuinely different source IP) | 400 | a real new IP does get a fresh bucket |

  The last row is what rules out the alternative explanation — that the
  limiter had fallen back to the proxy's socket address and was quietly
  putting every caller on earth in one bucket. A forged header is ignored; a
  real address is honoured. The global limits remain as a backstop, but they
  are not what is carrying this.
- **The iOS 17.0 deployment target has never run on iOS 17 or 18, and on this
  Mac it cannot.** Narrowed on 27 December, but not closed.

  What is now certain: the app cannot fail on iOS 17 for want of an API. The
  deployment target is 17.0 and there is not one `#available` or `@available`
  anywhere in `Pager/` or `NudgeContent/` — zero matches. Swift refuses to
  compile a call to anything newer than the target unless it is guarded, and
  there is nothing to guard, so every API in use existed in iOS 17.0.

  What is still unknown: whether it *looks and behaves* right there. SwiftUI
  moves layout between versions and notification presentation is exactly the
  sort of thing that shifts.

  Why it stays open: Apple no longer serves those runtimes to this toolchain.
  Under Xcode 27.2, every one of 17.0, 17.2, 17.4, 17.5, 18.0, 18.1, 18.2,
  18.4 and 18.5 answers `is not available for download`. The only installed
  runtime is iOS 26.5, and it is the only one obtainable. Closing this needs
  a runtime image downloaded by hand from developer.apple.com and added with
  `xcrun simctl runtime add` — and even then Xcode 27 may refuse one that
  old — or a physical device running iOS 17 or 18.

## Fixed on 27 December

Four holes found by going back over yesterday's work and actually running the
probes, rather than reasoning about the code. All four were real.

### Escalation could hand a question to somebody who had left

This one was mine, and it was introduced by shipping account deletion the day
before. A question freezes its route when it is asked. `DELETE /api/devices/:id`
expired questions **assigned to** the departing person — but said nothing about
questions where they merely sat *later* in the route. Escalation walked into
them anyway:

```
route order       : ['Ada', 'Grace']
assigned to       : Ada
next in route     : Grace  <- deleted
...
status            : pending
escalation_step   : 1
assigned_user_id  : 18d7191d-056c-44f3-a2f9-7ac779c0ae11
does that user exist?  NO — assigned to a deleted person
```

Nobody's phone had it. Ada, who was still there and could have answered, had
lost it. The agent then waited out the entire timeout for an answer no one had
been asked for.

`escalateDue` now walks past any stop whose user row is gone, to the next one
who is still on the team. If every remaining stop has left, the question stays
with whoever holds it: they are here and can still answer, which beats moving
it to no one.

`scripts/e2e-escalate.js` is the regression test. It waits for real sweeps
rather than calling `escalateDue()` directly, because the bug was in what the
timer did. It needs a server with short steps, so it is not in `npm run test:e2e`:

```
PORT=8820 PAGER_DB=/tmp/esc.db PAGER_MIN_STEP_MS=1000 PAGER_MAX_STEP_MS=2000 npx tsx src/index.ts
PAGER_SERVER=http://localhost:8820 npm run test:escalate
```

It was checked against the broken code before being trusted. On the shipped
version it fails; the second case prints the handover as a sequence, which is
the bug in one line:

| | holders, in order |
|---|---|
| before | `Bea -> NOBODY -> Zoe` |
| after | `Bea -> Zoe` |

Watching every holder, rather than sampling at the end, is deliberate: given
two sweeps the old code also arrived at Zoe eventually. It just parked the
question on a ghost for a full sweep on the way, and a final-state check calls
that a pass.

### Six 500s from a field of the wrong type

Handlers read `body.thing?.trim()` straight off the parsed JSON. A number has
no `.trim`, so the handler threw and the caller got an empty 500 — five of the
six on `/api/questions`, the endpoint agents talk to and the one least able to
ask a human what it did wrong.

`badFields()` checks the shape first and answers 400 naming the field. Absent
and null are still fine: every one of these fields is optional.

| sent | before | now |
|---|---|---|
| `/api/pair` `code: 123` | 500 | 400 `code must be a string` |
| `/api/devices` `inviteCode: 123` | 500 | 400 `inviteCode must be a string` |
| `/api/questions` `question: 123` | 500 | 400 `question must be a string` |
| `/api/questions` `options: "nope"` | 500 | 400 `options must be an array of strings` |
| `/api/questions` `context: {}` | 500 | 400 `context must be a string` |
| `/api/questions` `agent: 123` | 500 | 400 `agent must be a string` |

Two more of the same kind were found while fixing those and closed with them:
`tag` on `/api/questions`, and `answer` and `token` on the device endpoints.

### An unreadable timezone made somebody permanently on call

`isAwake` treats a zone it cannot parse as awake, so that a bad value never
silently stops somebody being paged. The cost was that a typo did the opposite:

```
timezone "Asia/Kolkata" -> isAwake = false
timezone "Not/A/Zone"   -> isAwake = true
```

Routing prefers awake people, so a typo put that person first in every route —
at three in the morning included, with nothing anywhere saying why. The default
hours are 09:00–22:00, not always-on, so this was live from the moment an
account was made.

The fix is at the gate, not in `isAwake`: keep unreadable zones out of the
column and that fallback goes back to being the safety net it was meant to be.
The two endpoints treat it differently on purpose:

- `PATCH .../profile` answers **400**. This is a person choosing their own
  zone, and it decides whether their phone may ring at 3am; a silent
  substitution is how they would find out the hard way it never took.
- `POST /api/devices` falls back to **UTC**. Registration is the wrong moment
  to refuse somebody an account over a timezone, a missing zone has always
  become UTC, and it can be corrected in settings.

### `POST /api/questions` had no ceiling

Authenticated is not the same as safe. Asking is the thing that makes a phone
buzz, so a leaked team token was a way to buzz a phone until the person turned
it off. Now 60 per ten minutes, 600 globally.

Counted per token, not per address — this is the first limit here that is. An
agent runs wherever it happens to run, and several agents share one team token,
so the address is noise and the token is the thing worth counting. The limiter
grew a `keyBy`; the token is hashed before it becomes a map key, so a
credential is not left sitting in memory to be printed by accident.

| | |
|---|---|
| a fresh token, 62 requests | 60 × 201, then 429 |
| `Retry-After` on the 429 | `600` |
| another team's token, same moment | 201 |

Rejected requests count towards the limit, which is intended: otherwise a
malformed flood is free.

### What was checked

All of it against a server on port 8820 with its own database, then the whole
suite again on a clean one:

| Suite | Result |
|---|---|
| `npm test` (routing) | all routing checks passed |
| `scripts/e2e.js` | 19 checks, all passed |
| `scripts/e2e-team.js` | 19 checks, all passed |
| `scripts/e2e-delete.js` | 15 checks, all passed |
| `scripts/e2e-escalate.js` | 11 checks, all passed (and fails on the old code) |
| `npx tsc --noEmit -p server` | clean |

Plus a 24-check probe covering all four fixes directly, including that a
well-formed question, a body of literal `null`, and a real timezone all still
work — a fix that only makes things stricter is easy to get wrong in the
direction nobody tests.

## Fixed on 26 December, after the first hardware test

- **A name typed with a trailing space** was stored and handed out that way in
  `assignedTo` and `answeredBy`. `cleanName()` in `index.ts` now trims on both
  sides of the 60-character cut — the slice itself could land on a space — and
  `db.ts` repairs rows saved before the trim existed. Verified against a copy
  of the production database: `[Chitraksh ]` became `[Chitraksh]`.
- **"Expires in 29:48" on the routing screen was frozen.** Computed once when
  the sheet opened. Now wrapped in `TimelineView(.periodic(by: 1))`, matching
  what `PairingView` already did. The age tag beside it was frozen the same
  way and is fixed with the 15-second cadence `QuestionCard` uses.
- **A deleted account's name still came back from the route endpoint.** This
  one mattered: the delete screen promises the name comes off the answers, and
  it did come off `answeredBy` — but every question freezes a copy of the route
  into `route_plan` when it is asked, and the route endpoint was reading the
  name out of that frozen copy. So the promise held everywhere except one
  endpoint. The read path now prefers the live row, and deletion rewrites the
  stored plans, so the name is gone from disk and not merely from the replies.
  `server/scripts/e2e-delete.js` covers both.
- **No rate limit on the two unauthenticated endpoints.** `POST /api/devices`
  made accounts without limit; `POST /api/pair` handed back the team's agent
  token to anyone holding a live six-character code, with nothing to slow down
  guessing. Both now go through `ratelimit.ts`.
- **`POST /api/devices/:id/subscription` chose a host the server would call.**
  It stored any `endpoint` string, and `push.ts` later sent a request to it —
  so any account holder could point the server at anything reachable from the
  container. Now requires `https:` and caps the lengths. Never exploited:
  production holds zero push subscriptions.
- **A request body of literal `null` returned 500.** It parses without error,
  so the `.catch` never fired and the first field read threw.
- **No body size limit.** Every JSON handler read the whole body before
  validating anything, including the two unauthenticated ones. Capped at 16 KB.

### Dependencies: 10 advisories to 0

The note that said two zod advisories had no upstream fix was out of date.
`agent-nudge` declared `zod ^3.24.1`, and the advisory covers every 3.x — the
fix only exists from 4.6.7, so there was nothing to move to inside the major.
The MCP SDK now accepts `^3.25 || ^4.0`, which made the move possible:

| | before | after |
|---|---|---|
| `mcp` | 10 advisories (2 critical, 4 high) | **0** |
| `server` + workspace | 2 moderate | **0** |

- `agent-nudge`: `zod` to `^4.6.7`, `@modelcontextprotocol/sdk` to `^1.32.3`.
  The package touches only `z.string`, `z.array`, `.min`, `.max`, `.optional`
  and `.describe`, all unchanged across the major, so the upgrade needed no
  source changes. It builds and the CLI still works.
- `server`: `@hono/node-server` to `^2.2.0`. This one was a major bump, which
  is why `npm audit fix` would not take it — the advisory range runs to 2.1.2,
  so every 1.x and most of 2.x is affected. Taken only after all four suites
  passed against it, plus the guards above and static serving, including the
  double-decoded path the advisory is actually about.
- The last one, a `semver` ReDoS, arrives through
  `better-sqlite3 → prebuild-install → node-abi`, so it only ever ran at
  install time, never on a request.

**`npm audit fix --omit=dev` prunes devDependencies from `node_modules`.** It
removed `typescript` locally and `npm run build` — which is half of Railway's
build command — stopped working. package.json and the lock were untouched and
`npm ci` restores it, so the deploy was never at risk, but a plain
`npm install` is needed afterwards before anything local will build.

### Scrolled content under the status bar: withdrawn, then verified

The bullet was stale. `4b0a1b2`, "Pin the welcome masthead", fixed this seven
minutes after the bullet was written; the masthead has had its own background
and sat outside the ScrollView ever since. Nothing to change.

That withdrawal was made by reading the code and the history, not by looking
at the screen, and it was listed as such until 27 December, when it was
actually run. At the default text size the welcome screen does not scroll at
all — everything fits, so the bug could not appear and running it would have
proved nothing. Forced to overflow with

```
xcrun simctl ui <udid> content_size accessibility-extra-extra-extra-large
```

the content scrolls behind the masthead and stops at its divider. The status
bar stays clear. Withdrawn correctly, and now seen.

## Testing against a real team

`server/scripts/seed-demo-team.js` builds a team of three in three timezones
with different expertise, pairs an agent, and prints the invite code and
token:

```bash
PAGER_SERVER=http://localhost:8799 node server/scripts/seed-demo-team.js --ask
```

Join from the app with the invite code it prints. Give yourself a tag nobody
else has — `legal` is free — and questions with that tag will route to you
first even when you are outside your working hours, which is the quickest way
to get a card on screen.
