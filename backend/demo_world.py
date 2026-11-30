"""The demo world: one recruiter login that puts itself back on every sign-in.

WHAT IT IS FOR. The app is shown to recruiters through a single shared login
(created by tools/demo_account.py). Whatever a visitor does there - swipes,
matches, reports, an edited bio, new photos - must not be waiting for the next
visitor. So the account has a SNAPSHOT (models.DemoSnapshot): its profile,
photos and settings, and which demo profiles have already liked it. Every new
sign-in puts all of that back before the app sees anything.

WHAT "NEW SIGN-IN" MEANS. The ID token's auth_time (auth.sign_in_time), which
Firebase keeps from the moment of signing in across the hourly token refresh.
The snapshot remembers when it was last applied; a sign-in newer than that is
a new visitor, anything older is the same visitor still using the app -
relaunching it, or coming back an hour later, does not wipe what they are in
the middle of.

THE WORLD IS SEALED. Demo profiles are is_demo rows with made-up uids, and
visibility.py keeps demo and real users out of each other's decks, so a reset
can clear every interaction that involves a demo user without asking whose it
was. Two visitors signed in at the same moment share one world, and the second
sign-in resets the first one's session; for a portfolio demo that is accepted
(and said in the README).

ONE ACCOUNT CANNOT BE TAKEN AWAY: DELETE /users/me refuses a demo account, or
the first curious visitor would lock out everybody after them.
"""

import datetime

from sqlalchemy import Date, DateTime, inspect, or_, select

import photo_storage
from account_deletion import _DEFAULT
from app_logging import logger
from database import models

#users columns the snapshot does not carry: identity, bookkeeping, and the
#flag that makes it a demo account in the first place
_NOT_SNAPSHOTTED = {"id", "firebase_uid", "created_at", "last_active", "is_demo"}

_SETTINGS_FIELDS = ("is_dark_mode", "is_match_notifications_on", "language")


def _now() -> datetime.datetime:
    return datetime.datetime.now(datetime.timezone.utc)


def _json_safe(value):
    if isinstance(value, (datetime.date, datetime.datetime)):
        return value.isoformat()
    return value


def profile_of(user: models.User) -> dict:
    """The user's profile as JSON, every column except the ones above."""
    return {
        column.key: _json_safe(getattr(user, column.key))
        for column in inspect(models.User).columns
        if column.key not in _NOT_SNAPSHOTTED
    }


def _restore_profile(user: models.User, profile: dict) -> None:
    #ONLY THE KEYS THE SNAPSHOT HAS. A column added after the snapshot was
    #taken keeps whatever it holds, rather than being nulled by a snapshot
    #that never knew about it.
    columns = {c.key: c for c in inspect(models.User).columns}
    for key, value in profile.items():
        column = columns.get(key)
        if column is None or key in _NOT_SNAPSHOTTED:
            continue
        if value is not None and isinstance(column.type, DateTime):
            value = datetime.datetime.fromisoformat(value)
        elif value is not None and isinstance(column.type, Date):
            value = datetime.date.fromisoformat(value)
        setattr(user, key, value)


def build_snapshot(db, account: models.User, liked_by: list[dict]) -> dict:
    """What the account looks like now, as the state to return to.

    `liked_by` is [{"firebase_uid": <demo profile>, "action": "like" or
    "super_like"}]: the swipes waiting for the visitor, so their first right
    swipe on one of those people is a match.
    """
    photos = db.query(models.Photos).filter(
        models.Photos.user_id == account.id
    ).order_by(models.Photos.display_order).all()
    settings = db.query(models.Settings).filter(
        models.Settings.user_id == account.id
    ).first()
    return {
        "profile": profile_of(account),
        "photos": [{"url": p.photo_url, "story": p.story} for p in photos],
        "settings": {
            field: getattr(settings, field) for field in _SETTINGS_FIELDS
        } if settings else {},
        "liked_by": list(liked_by),
    }


def reset(db, account: models.User, snapshot: models.DemoSnapshot) -> None:
    """Put the demo world back to `snapshot`. The caller commits.

    Storage and Firestore are not touched here - see after_reset, which runs
    once the response has gone.
    """
    data = snapshot.data
    world = select(models.User.id).where(models.User.is_demo.is_(True))

    #EVERY INTERACTION INSIDE THE DEMO WORLD. Notifications first: they point
    #at matches, and clearing them before the matches keeps the SET NULL from
    #rewriting rows that are about to go anyway.
    db.query(models.Notifications).filter(
        or_(models.Notifications.user_id.in_(world),
            models.Notifications.other_user_id.in_(world))
    ).delete(synchronize_session=False)
    db.query(models.Matches).filter(
        or_(models.Matches.user_a_id.in_(world),
            models.Matches.user_b_id.in_(world))
    ).delete(synchronize_session=False)
    db.query(models.UserSwipes).filter(
        or_(models.UserSwipes.user_id.in_(world),
            models.UserSwipes.target_id.in_(world))
    ).delete(synchronize_session=False)
    db.query(models.Reports).filter(
        or_(models.Reports.reporter_id.in_(world),
            models.Reports.reported_user_id.in_(world))
    ).delete(synchronize_session=False)

    _restore_profile(account, data.get("profile", {}))

    settings = db.query(models.Settings).filter(
        models.Settings.user_id == account.id
    ).first()
    if settings is None:
        settings = models.Settings(user_id=account.id)
        db.add(settings)
    for field, value in data.get("settings", {}).items():
        if field in _SETTINGS_FIELDS:
            setattr(settings, field, value)

    db.query(models.Photos).filter(
        models.Photos.user_id == account.id
    ).delete(synchronize_session=False)
    for order, photo in enumerate(data.get("photos", [])):
        db.add(models.Photos(
            user_id=account.id,
            photo_url=photo["url"],
            display_order=order,
            story=None if order == 0 else photo.get("story"),
        ))
    account.has_photos = bool(data.get("photos"))

    #the people already waiting on the visitor
    for liked in data.get("liked_by", []):
        liker = db.query(models.User).filter(
            models.User.firebase_uid == liked["firebase_uid"],
            models.User.is_demo.is_(True),
        ).first()
        if liker is None:
            logger.warning("demo reset: no demo profile %s", liked["firebase_uid"])
            continue
        db.add(models.UserSwipes(
            user_id=liker.id, target_id=account.id, action=liked["action"],
        ))

    snapshot.reset_at = _now()


def snapshot_photo_urls(db, user: models.User) -> list[str]:
    """The photos the demo account returns to, which nothing may delete.

    A visitor replacing a photo makes the ordinary sweep (photo_storage)
    delete the old file - and for the demo account that file is the one the
    next reset puts back. Without this the account came back pointing at a
    photo that no longer existed.
    """
    if not user.is_demo:
        return []
    snapshot = db.query(models.DemoSnapshot).filter(
        models.DemoSnapshot.user_id == user.id
    ).first()
    if snapshot is None:
        return []
    return [photo["url"] for photo in snapshot.data.get("photos", [])]


def maybe_reset(db, user: models.User, signed_in_at) -> bool:
    """Reset the demo world if `user` is the demo account on a new sign-in.

    Returns whether it did, so the caller can schedule after_reset.
    """
    if not user.is_demo or signed_in_at is None:
        return False
    #LOCKED, because the app sends several requests as it opens and two of
    #them arriving together must not both reset (or one reset while the other
    #reads half of it)
    snapshot = db.query(models.DemoSnapshot).filter(
        models.DemoSnapshot.user_id == user.id
    ).with_for_update().first()
    if snapshot is None:
        return False
    #the same visitor carrying on. The row lock goes when the request's
    #session closes; rolling back here would also discard work that is not
    #ours to discard.
    if snapshot.reset_at is not None and snapshot.reset_at >= signed_in_at:
        return False
    reset(db, user, snapshot)
    db.commit()
    db.refresh(user)
    logger.info("demo world reset for a new sign-in")
    return True


def after_reset(uid: str, snapshot_data: dict,
                firestore_db=_DEFAULT, bucket=_DEFAULT) -> None:
    """The parts of a reset outside Postgres. Never raises.

    Deletes every gallery file the snapshot does not use - including ones
    uploaded a minute ago, which the ordinary photo sweep would spare - and
    puts the push toggle back where the snapshot has it.
    """
    kept = [photo["url"] for photo in snapshot_data.get("photos", [])]
    photo_storage.delete_unused(
        uid, kept, [], bucket=bucket, grace=datetime.timedelta(0),
    )
    if firestore_db is _DEFAULT:
        import firebase_app
        firestore_db = firebase_app.firestore_db
    if firestore_db is None:
        return
    on = snapshot_data.get("settings", {}).get("is_match_notifications_on")
    if on is None:
        return
    try:
        firestore_db.collection("users").document(uid).set(
            {"match_notifications": bool(on)}, merge=True,
        )
    except Exception:
        logger.exception("demo reset: could not restore the push toggle")
