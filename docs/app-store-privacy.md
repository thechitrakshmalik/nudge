# App Store Connect — privacy answers

Fill these into **App Privacy** in App Store Connect. They must agree with
`ios/Pager/PrivacyInfo.xcprivacy`; Apple compares the two, and a mismatch is
a rejection.

Verified against the code on 26 December 2026, not copied from the manifest:
the app talks to exactly one host — the Nudge server — and contains no
analytics, crash-reporting, advertising or attribution SDK of any kind.

## First question

> Do you or your third-party partners collect data from this app?

**Yes.** (The app sends your name and your answers to the Nudge server.)

## Data types to declare

All four are **linked to the user** and **not used for tracking**, and the
only purpose is **App Functionality**.

| Category | Type | What it actually is |
|---|---|---|
| Contact Info | Name | What you type on the welcome screen, so teammates see who answered |
| Identifiers | Device ID | The APNs push token — the thing that makes the phone buzz |
| User Content | Other User Content | The answers people give, including free-text replies |
| Other Data | Other Data Types | Timezone, working hours and expertise tags — what routing runs on |

### For each one, answer

- Is this data used to track you? → **No**
- Is this data linked to your identity? → **Yes**
- Purposes → **App Functionality** only
  (not Analytics, not Product Personalization, not Advertising)

## Declare NOTHING for

Location (a timezone identifier is not location and Apple does not treat it
as such), Health & Fitness, Financial Info, Contacts, Browsing History,
Search History, Usage Data, Diagnostics, Purchases, Email Address, Phone
Number, Physical Address, Sensitive Info, Photos, Audio, Gameplay Content,
Customer Support, Advertising Data.

## Tracking

The app does no tracking, so **no App Tracking Transparency prompt** is
needed and `NSPrivacyTracking` stays `false`.

## Why "Other User Content" and not just "Other Data"

The original manifest filed everything that was not a name or a token under
*Other Data*. An answer somebody types is user-generated content, which is a
different heading on Apple's nutrition label. The manifest now declares both,
and the table above matches it. Under-declaring user content is the kind of
thing that is found later rather than at review, and it is corrected here.
