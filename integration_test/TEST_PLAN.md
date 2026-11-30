# End-to-end test plan

Tests that run the real app on a device against a real backend. The unit and widget tests in `test/` already cover the rules — feed filters, the setup-step rule, the chain's structure, upload invariants. These cover what only a device can show: the cache and the server agreeing after a restart, native screens (permission dialog, photo picker, notification shade), two people matching, and the network failing at the wrong moment.

**Why `integration_test/` and not `test/`:** `flutter test` runs everything under `test/` on the host with no device, on every run and in CI. Device tests there would break the unit suite. `flutter test integration_test` is the command that runs these on a phone.

## Where they run

| Need | Emulator (`Pixel_4_API_36`, Play image, API 36) | Real phone |
|---|---|---|
| Everything in sections A–H | yes | — |
| Release build with Play Integrity App Check | **no** — emulators fail Play Integrity | yes |
| How transitions *feel* (frame timing, perceived lag) | approximate | yes |
| Push delivery with the app killed by a phone maker's battery manager | no | yes |

So: the suite runs on the emulator; section **I** is a short manual pass on a real phone before each release.

## The environment (decide before writing code)

1. **Never production.** These tests create accounts, upload photos, report people and delete accounts. They run against a **local backend** (`uvicorn` on this PC; the emulator reaches it at `http://10.0.2.2:8000`) and the local test database — never Render, Neon or the live Firebase project. The second user needed for matches (`backend/tools/simulate_match.py`) refuses anything but localhost anyway.
2. **Firebase: the Emulator Suite (recommended) or a separate test project.** The emulators are isolated, resettable between runs, and can mark an email verified without a real inbox — which is otherwise the hardest step to automate. Plumbing needed: the app connects to the emulators behind a `--dart-define`; the backend's Admin SDK honours `FIREBASE_AUTH_EMULATOR_HOST`; and **`backend/photo_urls.py` will refuse emulator Storage URLs** (it only accepts `firebasestorage.googleapis.com`), so it needs a test-mode allowance.
3. **Native screens need Patrol.** Flutter's `integration_test` can drive the app's own widgets but cannot tap the OS notification-permission dialog, the photo picker, or a notification in the shade. [Patrol](https://pub.dev/packages/patrol) can. Alternatives, if adding it is unwanted: pre-grant the permission with `adb shell pm grant com.foitifinder.app android.permission.POST_NOTIFICATIONS`, and a test-only image source that returns files pushed with `adb push` — which skips testing the real picker.
4. **Test accounts** use `@uom.edu.gr` addresses (an allowed domain).
5. **Killing the app** for the resume tests: `adb shell am force-stop com.foitifinder.app`, then relaunch.

Tags below: **N** needs native automation (Patrol), **2U** needs a second user, **R** real phone only. **P0** must pass before a release, **P1** should, **P2** nice to have. *Guards* names the bug a test exists to keep fixed.

---

## A. Sign-up and sign-in

- **A1 · P0 — Sign up with a university email.** Sign up with `a1@uom.edu.gr`. *Expect:* the verify-email screen.
- **A2 · P0 — A non-university email is refused.** Sign up with `a2@gmail.com`. *Expect:* refused with a message, no account created.
- **A3 · P0 — Verification gates everything.** Before verifying, relaunch. *Expect:* still the verify screen. Verify. *Expect:* the Instagram step.
- **A4 · P0 — A finished account logs straight in.** Log in as a seeded finished account. *Expect:* the deck, no setup screens.
- **A5 · P1 — Wrong password.** *Expect:* the incorrect-password message, still on login.
- **A6 · P0 — Switching accounts leaks nothing.** Log in as user X, log out, log in as user Y. *Expect:* Y's profile, Y's notifications; nothing of X's on screen or in the bell.

## B. The setup flow, in order

- **B1 · P0 — Instagram handle.** Type `maria pap` → the space is never accepted; the field holds `mariapap`. Paste `https://www.instagram.com/maria.pap/?igsh=X` → saved as `maria.pap`. *Expect:* the photo step.
- **B2 · P0 · N — Three photos upload, and all three load.** With 2 photos the button is dimmed; add a third and upload. Then open the profile. *Expect:* three photos, every one loads (no 403), and Storage holds **three** objects under `users/<uid>/gallery/`. *Guards:* the same-millisecond filename collision that turned three photos into two.
- **B3 · P0 · N — Notifications come straight after the photos, and Allow does not hang.** Tap Allow → OS dialog → Allow. *Expect:* moves on to the age step within a second. *Guards:* the Firestore `update()` on a missing document that left the spinner up forever.
- **B4 · P0 — "Not now" moves on and is remembered.** Tap Not now; force-stop; relaunch. *Expect:* the age step, not the notifications question again.
- **B5 · P0 — Age is required, and says so where it matters.** Confirm with no date → the birthday field turns red with the reason. Skip with no date → same. Pick a date → Confirm. *Expect:* the profile questions.
- **B6 · P1 — Height is optional and validated.** Enter `30` → refused at the field. Clear it → Confirm works. Enter `182` → saved, shown on the profile.
- **B7 · P0 — The questions chain forward without showing the list.** Tap Hobbies, pick one, Next. *Expect:* Traits slides in over Hobbies; the list never reappears in between. Continue Next to Languages, Next. *Expect:* the date preferences screen, without scrolling to Continue. *Guards:* the pop-wait-push bounce.
- **B8 · P1 — Back from a question keeps the answer.** In the chain, pick traits, press Back. *Expect:* the list, with the trait count shown.
- **B9 · P1 — Every list question takes one answer.** For alcohol, smoking, dating intention, kids, religion, political view, orientation, and the four date preferences: pick one option, then another. *Expect:* only the second stays selected.
- **B10 · P0 — Finishing lands in the app, for good.** Finish the date preferences. *Expect:* the deck. Force-stop, relaunch. *Expect:* the deck again.

## C. Quitting mid-setup resumes on the right step

Each: reach the step, force-stop, relaunch. These are the tests that need a device — the bug they guard lived between the phone's cache and the server.

- **C1 · P0 — After the Instagram step.** *Expect:* the photo step.
- **C2 · P0 — After the photos uploaded.** *Expect:* the notifications question, **not** the photo step. *Guards:* the cache that never heard about `has_photos`.
- **C3 · P0 — After the notifications question.** *Expect:* the age step.
- **C4 · P0 — On the profile questions, after giving the age.** *Expect:* the profile questions, not the age step again.
- **C5 · P0 — On the date preferences.** *Expect:* the date preferences. *Guards:* `setup_details_done`.
- **C6 · P1 — App data cleared mid-setup.** `adb shell pm clear com.foitifinder.app`, log back in. *Expect:* setup resumes from what the server holds; the notifications question is asked again (it belongs to the phone).

## D. The deck

- **D1 · P0 — Swipes register.** Like, pass and super-like a card each. *Expect:* each animates out at once, and the server records each swipe.
- **D2 · P0 — "Not interested" from a profile removes the card.**
- **D3 · P0 — Reporting from a profile removes the card, for good.** Report; force-stop; relaunch. *Expect:* the card is gone and does not come back. *Guards:* the report that left the card on top.
- **D4 · P1 — Super likes run out politely.** Spend the week's allowance, try once more. *Expect:* refused with a message before the card moves.
- **D5 · P1 — A swipe made offline is delivered later, once.** Airplane mode on; like a card; airplane mode off; reopen. *Expect:* the like reaches the server exactly once (no duplicate match).
- **D6 · P1 — Hard filters hold.** With seeded profiles inside and outside my age, height, gender and language preferences. *Expect:* only those inside appear.

## E. Matching (two users)

- **E1 · P0 · 2U — A mutual like makes a match.** User B (seeded) likes me; I like B. *Expect:* the match page.
- **E2 · P0 · 2U · N — Sharing the handle notifies the other side, and the push opens the match.** I share; B is told. B taps the push. *Expect:* that match opens with my handle.
- **E3 · P1 · 2U — Declining a match.** *Expect:* gone for me; my like is turned into a pass; B is told nothing (declining is silent by design).
- **E4 · P1 — Removing a match from the matches page.** *Expect:* removed, listed under removed matches.
- **E5 · P2 · 2U — An unanswered match expires after three days.** Shift the match's timestamps in the local DB. *Expect:* gone from both lists on the next open.

## F. Notifications

- **F1 · P0 — The report notification opens its explanation.** File a report. *Expect:* "Thanks for reporting" in the bell; tapping opens the full text; it stays tappable after being read. *Guards:* the row that only dimmed.
- **F2 · P1 — The unread badge clears once everything is read.**
- **F3 · P1 · N — A push received while the app is closed opens the right screen.** Force-stop; trigger a push from B; tap it in the shade.

## G. Profile and settings

- **G1 · P0 — Profile edits survive a restart.** Change bio, a hobby and religion; force-stop; relaunch. *Expect:* all three kept.
- **G2 · P1 · N — Reordering and replacing photos.** Drag photo 3 to the front; replace photo 2. *Expect:* order kept after restart; every photo loads.
- **G3 · P1 · N — A failed photo upload deletes nothing.** Airplane mode on, replace a photo, save. *Expect:* an error about photos, and all original photos still there. *Guards:* the shortened sync list that deleted a photo.
- **G4 · P1 — Language switch.** EN → EL → EN. *Expect:* the whole UI switches, persists across restarts; a brand-new account starts in English.
- **G5 · P2 — Theme toggle persists across restarts.**
- **G6 · P1 — The notification switch in settings does not hang**, on and off.
- **G7 · P0 — Deleting an account.** Delete with the password. *Expect:* signed out; logging in again fails; the account's Storage photos are gone.

## H. When things go wrong

- **H1 · P0 — Backend unreachable at launch keeps the session.** Stop the local backend; relaunch. *Expect:* the retry screen, still signed in. Start the backend; Retry. *Expect:* the app continues.
- **H2 · P1 — A slow backend surfaces an error, and retry works.** Throttle or pause the backend past the 30s request timeout.
- **H3 · P1 — The update wall.** Raise `app_version.MINIMUM_BUILD` above the app's build locally. *Expect:* the update screen, before or after sign-in.
- **H4 · P2 — Largest system font on the setup screens.** *Expect:* nothing overflows or clips.

## I. Real phone, before each release (manual)

- **I1 · P0 · R — A release build signs in and loads the deck** with Play Integrity App Check enforced.
- **I2 · P1 · R — The setup chain and page transitions feel smooth**; watch for dropped frames.
- **I3 · P1 · R — Pushes arrive with the app killed** after an hour in the background.

---

## Not here on purpose

Already pinned by unit tests in `test/` or `backend/tests/`, where they are faster and more exact: the feed's filter rules and NULL handling, the setup-step rule (`setup_steps_test.dart`), the chain never uncovering the list (`profile_field_chain_test.dart`), the photo-upload invariants, glyph coverage for both languages, single-answer questions. An end-to-end test of those would be slower and say less.
