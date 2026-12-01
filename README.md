## FoitiFinder

**FoitiFinder** is a dating app for Greek university students. Account creation is gated on a **verified university email address** — the backend checks the address against the registrable root domains of all 24 Greek public universities, and it reads that address from the verified Firebase token rather than from the request body, so the rule cannot be bypassed by calling the API directly.

It has **no chat**. A mutual like opens a one-time exchange: both sides confirm, and only then does each receive the other's Instagram handle. That single decision shapes most of the system — there is no inbox to find a connection in later, so every path that hands a handle over, or that could destroy the only record of one, is guarded on the server rather than in the UI.

A Flutter app (`lib/`), a FastAPI + PostgreSQL backend (`backend/`), and Firebase for identity, photo storage and push. 768 tests (439 backend, 329 widget/unit).

### 🎥 Demo

[![Watch the FoitiFinder demo](https://img.youtube.com/vi/nyg57k5ma9A/hqdefault.jpg)](https://youtu.be/nyg57k5ma9A) 

> ▶️ **[Watch the full demo on YouTube](https://youtu.be/nyg57k5ma9A)**

> The video is from an earlier build and does not yet show matching, the notification bell or the Instagram exchange.

### 🔑 Try it

Download the APK from [Releases](../../releases/latest) and open it on an Android phone. Because it is not installed from the Play Store, Android asks once whether to let **Play Protect scan the app** ("Play Protect hasn't seen this app before"): choose **Scan app**, and it installs normally once the check is done.

Sign-up needs a verified Greek university email, so the app has a **shared demo login** instead:

| | |
|---|---|
| Email | `predator.dot.games@gmail.com` |
| Password | `FoitiDemo#2026` |

The demo account lives in a world of its own: it only ever sees demo profiles, and real users never see it. **Every time someone logs in to it, the whole demo world is put back to its starting state** — swipes, matches, reports, profile edits and uploaded photos are all undone, and two of the demo profiles (Danai and Katerina) have already liked you, so a right swipe on either is an instant match. Share your Instagram on that match and the demo profile says yes straight away, so you see the handle exchange complete. The faces are AI-generated; none of them is a real person. Relaunching the app keeps your session; logging out and back in starts over. The account itself cannot be deleted.

> ⚠️ Two people logged in to the demo at the same moment share one world, and the second login resets the first one's session.

How it works: [`backend/demo_world.py`](backend/demo_world.py). To build or rebuild it: [`backend/tools/demo_account.py`](backend/tools/demo_account.py).

---

## What it does

**Discovery**
* Physics-based swipe deck — drag, rotation and velocity, with **Like** (right), **Pass** (left) and **Super Like** (up), live "like/pass" stamps that track drag distance, and background cards that interpolate position and scale as you drag.
* A sliding-window buffer: 20 cards per fetch, refilled at 10 remaining, with a 5-deep history for rewind. The deck sends the server the cards it is already holding — including the targets of swipes still queued offline — so every page is entirely new rather than filtered down on arrival.
* Photos for the top two cards are pre-cached before they are needed.
* Tapping a card opens the full profile in a shared-element transition: the photo, the six stat pills and the action buttons all fly to their new positions rather than cutting.

**Matching**
* A like you have received never appears in the deck — it lives on the Likes page, where you can see the whole profile before deciding.
* A mutual like creates a match and opens the match page, which asks each side to confirm before anything is exchanged.
* A notification bell in the app bar of every main page, backed by a `notifications` table rather than by push alone.

**Profiles**
* 3–6 photos (enforced server side, not just in the picker), each with an optional "story" caption.
* Bio, interests from a curated catalogue, education, languages, occupation, location by Greek prefecture, pronouns, height, and single-answer fields for religion, politics, smoking, drinking and kids.
* Date preferences: gender, age range and height range, applied as query filters on the feed.

**Shell**
* `IndexedStack` tab shell that preserves per-tab state, with `PopScope` handling in-tab history before the app exits.
* Material 3 light/dark themes, English and Greek (`.arb`), preferences persisted in `SharedPreferences`.
* Firebase App Check (Play Integrity in release, debug provider in debug builds) so the API only answers this app.

---

## How it's built

```
Flutter app                      FastAPI backend                 Managed services
-----------                      ---------------                 ----------------
pages/      screens              auth.py      who is calling --> Firebase Auth
widgets/    shared UI            routers/     25 endpoints        (ID token verify)
providers/  Provider state       database/    SQLAlchemy models
services/   api + swipe queue    notifications.py  push+record -> FCM / Firestore
models/     json <-> dart                                         Firebase Storage
                                 alembic/     6 migrations    --> PostgreSQL
    |                                   ^                          (Neon in prod)
    |   https, Bearer <firebase id token>|
    +------------------------------------+
```

The app talks to the backend over HTTPS and never to the database. Every request carries a Firebase ID token; the backend verifies it and takes the caller's identity from the verified claims. Firebase Storage holds the photos (the app uploads directly and sends the backend only the URL), and FCM delivers pushes, with the device token kept in Firestore.

Deployed on Render (backend) and Neon (Postgres), with `/health` as a database-free keep-alive target — see the note in `backend/main.py` for why it must not open a connection.

---

## Engineering decisions worth reading

These are the ones where the obvious implementation was wrong, and the code says why in place. If you only want to read a few files: `backend/auth.py`, `lib/services/swipe_queue.dart`, `backend/routers/matches.py`, `backend/database/models.py`.

**Identity comes from the token and from nowhere else.** A Firebase UID is an identifier, not a credential — an endpoint that accepts one from a path or body lets anyone act as anyone whose uid they know. Three dependencies in `auth.py` are the only source of "who is calling": `verified_claims` verifies the JWT, `verified_email_uid` additionally requires a verified email (every endpoint except account creation and `GET /users/me`, both of which have to work *before* verification), and `current_uid` for the rest. Putting it in a dependency is also what makes the whole backend testable without Firebase — see Testing.

**A swipe is delivered, not just sent.** The deck animates first and registers after, which is right (a card must never wait on the network) but means a failed request has no card left to put back; by the time a timeout returns, the user has swiped past two more people. So `SwipeQueue` retries, and the retry policy is three rules rather than a count: only retry what retrying can fix (network, timeout, 5xx, 429, 401 — any other 4xx is a refusal that will not change), two quick retries before it stops blocking, then park it on disk and retry on *events* (launch, resume, any successful swipe) rather than on a timer, giving up by age rather than by attempt count. This is only safe because `POST /swipes` reads the existing row and writes only when the action changed, so the same swipe sent ten times is one row — and the notifications it can produce are guarded the same way. Without that, a retry queue is a duplicate-match generator.

**Whoever liked you IS in your deck, and the card does not say so.** This is the reverse of what the app used to do, and the reverse of what this paragraph used to claim. Holding likers back protected a guaranteed match from being thrown away with a flick — but every match then arrived on a separate likes page, which left the deck, the app's main screen, unable to produce the thing the app is for. There is no likes page now and no `/likes` endpoint, so nobody is ever told a like is waiting; a pass on somebody whose interest you did not know about is simply a pass. The hiding is the product: a card that announced "they like you" would turn every such swipe into a formality, and it is what a "see who liked you" tier would be sold on later. A super like is the single exception, because the sender spent one of two a week to waive their own privacy. Two composite indexes on `user_swipes` carry it — `(user_id, target_id)` for "what have I done" and `(target_id, action)` for "who super liked me"; the table previously had an index on `id` only, which nothing filters on.

**Notifications are a table, because a push is only a nudge.** Most of the bell is derivable from `matches` — one side confirmed is "your turn", both confirmed is "you are connected". A *decline* is not: it deletes the match, so the only record that it happened would be a push that may never arrive and can be swiped away. Stored, the app can be told the truth on next launch whatever FCM did. Likes are not in the bell either — there is no page left that could show them, and a bell filling up with "someone liked you" is a bell nobody reads. The one entry that is about nobody else is `report_received`: it carries no match and no person, opens nothing, and exists because the snackbar that thanks you for a report is gone in four seconds and reporting is the one thing somebody does here and then wonders about afterwards.

**A completed match cannot be undone.** Once both sides have confirmed, the handles have been read, and nothing can take back something somebody has already seen — so `POST /matches/{id}/decline` answers 409 on a revealed match instead of deleting the row. This was a real bug: reopening an already-answered notification put a decline button in front of the user and destroyed a finished match. The fix is in three places at once, which is the point — the server refuses it, the server computes an `actionable` flag so the client knows the row is no longer a link, and a widget test pins the flag's effect.

**Declining tells nobody.** Not even the side that was waiting on the answer, which is what this paragraph used to claim happened. A push there would say only that somebody said no, with nothing to do about it; the match simply leaves their list, which is also how an expired one goes. Declining as the side that *completed* the match is silent for a stronger reason: they were never informed a match existed, so "someone matched with you and then changed their mind" would be news of a rejection they could not have seen coming. The `match_declined` notification kind still exists in the schema and the app still renders it correctly, carrying no `match_id` because the row it would point at has just been deleted — nothing writes one.

**What a profile endpoint leaves out.** `GET /users/{id}/profile` builds its response field by field rather than serialising the model: no email, no `firebase_uid`, no preferences, and no `instagram_handle`. A column added to `User` cannot leak through it by default — somebody has to add a line. The handle crosses between two users in `confirm_match` and nowhere else, and only when both of them have asked for it.

**One cache key per photo.** The same image was being requested three ways (decoded at 800px, undecoded, and through a bare `NetworkImage`), so moving from the deck to the profile page was a cache miss that flashed the placeholder over a photo already on screen. `profilePhotoProvider()` is now the only way the app builds an image provider, with one decode width for full-screen and one for thumbnails — `memCacheWidth` is part of the provider's identity, so "the same photo at a different decode width" is a different cache entry.

**Shared-element transitions that survive the overlay.** Hero flights are painted in an `OverlayEntry` above every route, so no page widget can draw on top of one — which is why the name/age pills used to vanish on tap and the stat container slid *under* the photo. The photo, its scrim and its pills are one Hero with a custom `flightShuttleBuilder`, so they fly together, and the body slide is driven by the route animation rather than by a local controller (a pushed route is parked offstage for one frame, during which `ModalRoute.animation` reports itself complete — which is why a status listener never fired).

---

## The data model

Seven tables. The migration history was squashed into a single baseline: the
first twenty could not build a database from nothing, because the chain's base
altered a `photos` table no migration ever created — the original schema came
from `create_all` and Alembic was adopted afterwards with no baseline. The
replaced revisions are in git history. The test suite now builds its database
with `alembic upgrade head`, so every run proves the chain still produces the
schema the tests rely on.

| table | holds |
| --- | --- |
| `users` | profile, preferences, `firebase_uid`, `instagram_handle`, `university` (derived from the verified email, not client-writable) |
| `photos` | one row per photo with `display_order` (0 is the profile picture) and an optional story caption |
| `user_swipes` | `(user_id, target_id, action, timestamp)` — the deck's exclusion list, the super-like badge, and the match check, all from one table |
| `matches` | the two participants plus `a_confirmed_at` / `b_confirmed_at`: mutual likes make the row, these two columns decide whether anything is exchanged |
| `notifications` | what the bell shows; `match_id` is `ON DELETE SET NULL` so a notification outlives the match it pointed at |
| `settings` | per-user app settings |
| `reports` | who reported whom, the category/subcategory pair, and the free text; `reported_user_id` is `ON DELETE SET NULL` so the row outlives an account that leaves |

Age is **derived, never stored** — `birthday` is the column, and the feed's age filter is expressed as birthday cutoffs rather than age comparisons, so the comparison stays index-usable and nobody's age goes stale.

---

## API surface

25 endpoints. **23 take identity from the verified token and none takes a uid as a parameter**; the two that take no authentication at all are `/health` and `/app/minimum-build`, both deliberately — a build old enough to be refused may also be old enough to get signing in wrong, so an update wall behind a login is a wall with a door beside it.

| endpoint | what it does |
| --- | --- |
| `POST /users/` | create an account — re-checks the university domain server side |
| `GET` `PATCH` `DELETE /users/me` | own row; `PATCH` treats `""` as "clear this" and `null` as "leave alone" |
| `POST /users/me/active` | last-seen, so the feed can rank a dormant account down |
| `GET` `PATCH /users/settings` | app settings |
| `GET /users/feed` | the deck: excludes self and everyone already swiped. People who liked you ARE offered, with nothing on the card to say so |
| `GET /users/{id}/profile` | another user, field by field, without the handle |
| `GET` `POST /photos` · `PUT /photos/sync` · `PUT /photos/story` | photo rows; `sync` replaces the set and enforces 3–6 |
| `POST /swipes` | records a swipe, creates the match when it completes one, idempotent |
| `GET /swipes/super-likes` | how many of the week's two are left |
| `GET /matches` · `POST /matches/{id}/confirm` · `POST /matches/{id}/decline` | the exchange; `confirm` is idempotent, `decline` is 409 once revealed |
| `GET /matches/removed` · `DELETE /matches/{id}` | hiding a finished match from your own list only, and reading back what you hid |
| `POST /reports` | files a report, drops the person from your deck, hides your side of the match, and puts a `report_received` row in your own bell — one transaction |
| `GET /notifications` · `POST /notifications/{id}/read` | the bell: the match kinds, plus that acknowledgement, which names nobody and opens nothing |
| `GET /health` | keep-alive; touches nothing, including the database |
| `GET /app/minimum-build` | the oldest build this API will talk to; no auth, no database |

There is no `/likes`. It existed, was never called by the app once the likes page was removed, and went with it.

`main.py` includes the routers in a load-bearing order: FastAPI matches routes in registration order, so `/users/me` must be registered before `/users/{user_id}/profile`, or "me" is read as a user id.

---

## Testing

**439 backend tests** (`backend/tests/`) run against a **real PostgreSQL**, not SQLite — the models use Postgres arrays and a migration calls `array_replace`, and a test that passes against a different engine than production is worse than no test. Each test runs on a connection inside an outer transaction with a `join_transaction_mode="create_savepoint"` session, rolled back afterwards: endpoints call `db.commit()` as normal, that commits a savepoint, and the rollback takes it with it. The database is therefore empty between tests and nothing is ever written.

**No Firebase is needed at all**, because identity is a dependency and a dependency can be replaced:

```python
app.dependency_overrides[verified_email_uid] = lambda: "uid-alice"
```

Tests act as a user by swapping that uid — no token, no network, no key file. Pushes go to a recorder, so a test can assert that somebody *would* have been notified. `conftest.py` refuses to run against anything that is not a local database named like a test one.

The suites cover the full permutation matrix of two people deciding about each other — A likes B, B likes back, who confirms first, who declines when, what each side is told and what they are deliberately not told — plus privacy (what each endpoint refuses to return), the photo count rules, and the 422/403/404/409 paths.

**329 Flutter tests** (`test/`) cover the swipe queue's retry and give-up rules, the image cache-key identity, the profile slide transition, the match page's one-way-door guards (dead buttons for the first instant, two-tap share, the dialog naming the handle, cancel sending nothing, back blocked for the side that just swiped) the notification list's per-kind wording and tappability, which language the app starts in before anybody has chosen one, that setup offers every profile field Edit Profile does, that a set of photo uploads is all-or-nothing with no two landing on one Storage object, that quitting setup at any step resumes on that step, and that every choice question takes exactly one answer.

```bash
flutter test                                    # 99
cd backend && python -m pytest                  # 152
```

> Widget tests do not load the app's font: every glyph becomes a full-width box, so a label measures roughly 40% wider than on a device. The two page tests use a 440pt surface for that reason, not because the app needs one — the note is in `test/notifications_page_test.dart`.

---

## Tech stack

* **Frontend:** Flutter (Dart `>= 3.8.1`), Provider for state
* **Backend:** Python, FastAPI, SQLAlchemy, Alembic, Pydantic
* **Database:** PostgreSQL (Neon in production)
* **Identity:** Firebase Auth (email/password) + App Check
* **Media:** Firebase Storage, uploaded directly from the client
* **Push:** Firebase Cloud Messaging, device tokens in Firestore
* **Hosting:** Render
* **Local storage:** `SharedPreferences`

**Notable packages:** `provider`, `firebase_auth` / `firebase_core` / `firebase_app_check` / `firebase_messaging` / `firebase_storage` / `cloud_firestore`, `cached_network_image`, `image_picker`, `connectivity_plus`, `flutter_localizations`, `permission_handler`, `sentry_flutter`, `url_launcher`, `package_info_plus`.

---

## Repo layout

```
lib/
  pages/        auth_pages, main_pages, profile_pages, sign_up_set_up
  widgets/      photo_card, profile_photo, main_app_bar, primary_button, ...
  providers/    profile, settings, notifications
  services/     api_services, swipe_queue, image_service, error_reporting
  models/       json <-> dart
  wrappers/     auth / setup / internet gates that decide the first screen
  constants/    university domains, interest catalogue, Greek prefectures
  l10n/         en + el
backend/
  main.py           the app: router include order and the 422 handler
  auth.py           who is calling
  routers/          endpoints grouped by resource
  api_models.py     response shapes
  notifications.py  send a push AND record the row
  keep_warm.py      pings its own /health so Render never spins it down
  database/         models, schemas, engine
  alembic/          migrations
  tests/            439 tests + conftest
  tools/            seed_local.py, simulate_match.py
test/               flutter tests
```

`backend/tools/simulate_match.py` is worth a mention: a seeded profile has a made-up `firebase_uid`, no Firebase account and therefore no token, so there is no way to act "as" one over HTTP — which is the auth design working as intended. It plays the other side by calling the real endpoint functions directly, so the rules under test are the live ones, and it refuses to run against anything but localhost.

---

## Getting started

Two parts run together: the Flutter app (`lib/`) and the FastAPI backend (`backend/`), both against the same Firebase project.

### Prerequisites

* **Flutter SDK** — Dart `>= 3.8.1` (run `flutter doctor` first)
* **Python 3.10+**
* **PostgreSQL 13+**
* **A Firebase project** with Authentication (Email/Password), Firestore, Cloud Messaging and Storage enabled
* Android Studio and/or Xcode for an emulator/simulator

> **Secrets are not in the repo.** `backend/.env`, `backend/serviceAccountKey.json`, `lib/firebase_options.dart`, `android/app/google-services.json` and `ios/Runner/GoogleService-Info.plist` are all gitignored. After forking you create them yourself.

### 1. Fork & clone

```bash
git clone https://github.com/<your-username>/FoitiFinder.git
cd FoitiFinder
```

### 2. Backend

```bash
cd backend

python -m venv venv
venv\Scripts\Activate.ps1        # Windows (PowerShell)
# source venv/bin/activate       # macOS / Linux

pip install -r requirements.txt
```

**Create the database and the schema:**

```bash
createdb foitifinder             # or: psql -c "CREATE DATABASE foitifinder;"
copy .env.example .env           # then edit DATABASE_URL inside backend/.env
alembic upgrade head
```

**Add the Firebase Admin key.** [Firebase Console](https://console.firebase.google.com/) → **Project settings → Service accounts → Generate new private key** → save as `backend/serviceAccountKey.json` (exact name).

**Run it**, from the `backend/` folder:

```bash
uvicorn main:app --reload --host 0.0.0.0 --port 8000
```

Interactive API at `http://127.0.0.1:8000/docs`. The first log line prints the host and database name it connected to — worth reading, because a `DATABASE_URL` exported in the shell beats `backend/.env` and will quietly serve production data on localhost.

**Tests** need a second, local database named `foitifinder_test`:

```bash
createdb foitifinder_test
pip install -r requirements-dev.txt
python -m pytest
```

**A world to develop against:**

```bash
python tools/seed_local.py --email you@uoa.gr   # profiles to swipe on
python tools/simulate_match.py --uid <your firebase uid>
```

### 3. Firebase (client side)

```bash
dart pub global activate flutterfire_cli
flutterfire configure
```

This writes `lib/firebase_options.dart` and the platform files. Alternatively drop `google-services.json` into `android/app/` and `GoogleService-Info.plist` into `ios/Runner/` per the [FlutterFire setup](https://firebase.google.com/docs/flutter/setup). Both are gitignored.

Debug builds use App Check's debug provider, which only works for devices whose debug token you have registered in the Firebase console — register it, or the API will reject every call.

### 4. Frontend

```bash
flutter pub get
flutter gen-l10n          # English + Greek
```

**Point the app at your backend.** It defaults to `http://127.0.0.1:8000`; override at compile time:

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000          # Android emulator
flutter run --dart-define=API_BASE_URL=http://YOUR_LAN_IP:8000       # device on the same network
```

A USB-connected phone can reach the host loopback instead, which avoids the LAN entirely:

```bash
adb reverse tcp:8000 tcp:8000
flutter run
```
