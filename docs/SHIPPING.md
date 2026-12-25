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
| Screenshots | five at 6.9" (1320x2868), in `docs/screenshots/6.9/` |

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

### 1. Deploy the server — done, 25 December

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

### 2. Verify the notification content extension on your phone

It has been built, embedded and signed, and the code has been fixed twice
since — but it has never actually been seen on a lock screen. This is the one
thing no simulator can prove: content extensions need a real APNs push.

The check: install, send a two-option question, lock the phone, and confirm
the notification expands to show the real option titles rather than a plain
banner.

### 3. Make the archive from Xcode, not the command line

`xcodebuild archive` hangs. Codesigning the device build blocks on a
login-keychain authorization dialog, which no headless build can clear — it
sat for thirteen minutes on the same `codesign` process with no output before
it was killed. Open Xcode, Product → Archive, and click **Always Allow** when
the keychain asks, so it stops asking.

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

### 5. Publish the npm package

`mcp/` has branding fixes (`claude mcp add nudge`, the MCP server reports
itself as `nudge`, the setup advice no longer describes the old web app).
Version is still `0.1.0`; bump and publish when you are ready.

### 6. App Store Connect

- Screenshots at 6.9" (1320×2868)
- Description, keywords, support URL
- Privacy labels — these must match `PrivacyInfo.xcprivacy`: name, device
  identifier, and the questions and answers, all linked to the user, none
  used for tracking
- The bundle ID is `com.chitrakshmalik.nudge` and cannot be changed after the
  first submission

## Known, not fixed

- **The root URL serves the old web app.** `https://nudge-production-…` shows
  the pre-native PWA, in the dark/amber design from before the rebrand, with
  its own IndexedDB credentials. It works, but it is the first thing anyone
  who finds the domain sees. Either make it a landing page or stop serving it.
- **The web PWA icons are still the old mark** (`web/icon-*.png`, dark tile,
  amber light). `server/scripts/gen-icons.js` draws a different shape from the
  current signal lamp entirely.
- **The pairing code does not refresh when it expires.** After ten minutes the
  screen still shows a dead code; you have to leave and come back.
- **"Expires in 29:48" on the routing screen is frozen** — it is computed once
  when the sheet opens rather than ticking.
- **Scrolled content passes under the status bar** on the welcome screen, so
  the accent square can sit behind the clock if you push the scroll far enough
  with the keyboard up.
- **No rate limit on `POST /api/devices`.** Anyone can create unlimited teams.
  Fine today, not fine at the scale you are aiming for.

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
