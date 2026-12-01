"""The demo login puts itself back on every sign-in, and never meets real users.

WHAT IT IS FOR. Recruiters share one demo account. Whatever a visitor does has
to be gone for the next one, so each NEW sign-in (the token's auth_time)
restores the account from its snapshot - and the same visitor relaunching the
app must not lose what they are in the middle of.
"""

import datetime

import pytest

import demo_world
import main
from auth import sign_in_time
from database import models
from photo_urls import download_url_base


def _at(minutes_from_now: float) -> datetime.datetime:
    return (datetime.datetime.now(datetime.timezone.utc)
            + datetime.timedelta(minutes=minutes_from_now))


@pytest.fixture
def signed_in():
    """`signed_in(when)` - the sign-in time the next requests carry."""

    def _set(when):
        main.app.dependency_overrides[sign_in_time] = lambda: when

    return _set


@pytest.fixture
def world(db, make_user, swipe):
    """A demo account with a snapshot, three demo profiles and one real user.

    Danai has already liked the account and Katerina super liked it - that is
    the state every visitor starts from.
    """
    account = make_user(name="Maria", is_demo=True, photos=3,
                        bio="Original bio", preferred_gender="Everyone")
    danai = make_user(name="Danai", is_demo=True)
    katerina = make_user(name="Katerina", is_demo=True)
    eleni = make_user(name="Eleni", is_demo=True)
    real = make_user(name="Real person")
    db.add(models.Settings(user_id=account.id, is_dark_mode=False,
                           is_match_notifications_on=True, language="en"))
    db.flush()

    liked_by = [
        {"firebase_uid": danai.firebase_uid, "action": "like"},
        {"firebase_uid": katerina.firebase_uid, "action": "super_like"},
    ]
    snapshot = models.DemoSnapshot(
        user_id=account.id,
        data=demo_world.build_snapshot(db, account, liked_by),
        reset_at=_at(-60),
    )
    db.add(snapshot)
    demo_world.reset(db, account, snapshot)
    snapshot.reset_at = _at(-60)
    db.flush()
    return {"account": account, "danai": danai, "katerina": katerina,
            "eleni": eleni, "real": real, "snapshot": snapshot}


def _swipes_on(db, user):
    return sorted(
        (s.user_id, s.action) for s in db.query(models.UserSwipes).filter(
            models.UserSwipes.target_id == user.id)
    )


class TestTwoWorlds:
    def test_the_demo_account_sees_only_demo_profiles(self, world, as_user):
        names = {c["name"] for c in
                 as_user(world["account"]).get("/users/feed").json()}
        assert "Real person" not in names
        #Danai and Katerina are in it too: liking the visitor first does not
        #take somebody out of the visitor's deck
        assert {"Danai", "Katerina", "Eleni"} <= names

    def test_a_real_user_never_sees_a_demo_profile(self, world, as_user):
        names = {c["name"] for c in
                 as_user(world["real"]).get("/users/feed").json()}
        assert names.isdisjoint({"Maria", "Danai", "Katerina", "Eleni"})

    def test_a_swipe_cannot_cross_the_line(self, world, as_user):
        response = as_user(world["account"]).post(
            "/swipes", json={"target_id": world["real"].id, "action": "like"})
        assert response.status_code == 404

    def test_nor_can_a_report(self, world, as_user):
        response = as_user(world["account"]).post("/reports", json={
            "reported_user_id": world["real"].id,
            "category": "fake_profile", "subcategory": "other",
        })
        assert response.status_code == 404


class TestTheReset:
    def _make_a_mess(self, db, world, swipe):
        account = world["account"]
        swipe(account, world["eleni"], "like")
        swipe(account, world["danai"], "like")
        match = models.Matches(user_a_id=world["danai"].id, user_b_id=account.id)
        db.add(match)
        db.flush()
        db.add(models.Notifications(user_id=account.id, kind="match",
                                    match_id=match.id,
                                    other_user_id=world["danai"].id))
        db.add(models.Reports(reporter_id=account.id,
                              reported_user_id=world["katerina"].id,
                              category="fake_profile", subcategory="other"))
        account.bio = "A recruiter was here"
        account.interest_tags = ["Changed"]
        db.query(models.Photos).filter(models.Photos.user_id == account.id).delete()
        db.add(models.Photos(user_id=account.id, display_order=0,
                             photo_url="https://example.com/uploaded.jpg"))
        db.query(models.Settings).filter(
            models.Settings.user_id == account.id
        ).update({"is_dark_mode": True, "language": "el"})
        db.flush()

    def test_a_new_sign_in_puts_everything_back(
            self, db, world, swipe, as_user, signed_in):
        account = world["account"]
        self._make_a_mess(db, world, swipe)

        signed_in(_at(0))
        body = as_user(account).get("/users/me").json()

        assert body["bio"] == "Original bio"
        assert body["is_demo"] is True
        assert len(body["photo_urls"]) == 3
        assert "https://example.com/uploaded.jpg" not in body["photo_urls"]
        settings = db.query(models.Settings).filter(
            models.Settings.user_id == account.id).one()
        assert (settings.is_dark_mode, settings.language) == (False, "en")
        assert db.query(models.Matches).count() == 0
        assert db.query(models.Notifications).count() == 0
        assert db.query(models.Reports).count() == 0
        #nothing the visitor did survives, and the people waiting on the next
        #visitor are waiting again
        assert db.query(models.UserSwipes).filter(
            models.UserSwipes.user_id == account.id).count() == 0
        assert _swipes_on(db, account) == sorted([
            (world["danai"].id, "like"), (world["katerina"].id, "super_like"),
        ])

    def test_the_same_visitor_relaunching_keeps_their_session(
            self, db, world, swipe, as_user, signed_in):
        account = world["account"]
        signed_in(_at(0))
        as_user(account).get("/users/me")          # signs in: reset
        swipe(account, world["eleni"], "like")     # does something
        db.flush()

        as_user(account).get("/users/me")          # same sign-in, later
        assert db.query(models.UserSwipes).filter(
            models.UserSwipes.user_id == account.id).count() == 1

    def test_a_sign_in_older_than_the_last_reset_changes_nothing(
            self, db, world, swipe, as_user, signed_in):
        account = world["account"]
        swipe(account, world["eleni"], "like")
        db.flush()
        signed_in(_at(-120))
        as_user(account).get("/users/me")
        assert db.query(models.UserSwipes).filter(
            models.UserSwipes.user_id == account.id).count() == 1

    def test_real_accounts_are_never_reset(
            self, db, world, swipe, as_user, signed_in):
        real = world["real"]
        real.bio = "Mine"
        db.flush()
        signed_in(_at(0))
        assert as_user(real).get("/users/me").json()["bio"] == "Mine"

    def test_the_demo_account_cannot_be_deleted(self, world, as_user):
        response = as_user(world["account"]).delete("/users/me")
        assert response.status_code == 403
        assert response.json()["detail"] == "demo_account"


class FakeBlob:
    def __init__(self, bucket, name, created):
        self._bucket, self.name, self.time_created = bucket, name, created

    def delete(self):
        self._bucket.deleted.append(self.name)


class FakeBucket:
    name = "test-bucket"

    def __init__(self, files):
        self._files, self.deleted = files, []

    def list_blobs(self, prefix):
        return [FakeBlob(self, n, t) for n, t in self._files.items()
                if n.startswith(prefix)]


def test_after_a_reset_even_a_minute_old_upload_is_deleted():
    """The ordinary sweep spares fresh uploads (one may be mid-save); the
    reset must not, or a visitor's photo would outlive their visit."""
    gallery = "users/demo-uid/gallery/"
    kept = download_url_base("test-bucket", gallery + "a.jpg") + "?alt=media"
    bucket = FakeBucket({
        gallery + "a.jpg": _at(-600),
        gallery + "visitor.jpg": _at(-1),
    })
    demo_world.after_reset(
        "demo-uid", {"photos": [{"url": kept}], "settings": {}},
        firestore_db=None, bucket=bucket,
    )
    assert bucket.deleted == [gallery + "visitor.jpg"]


def test_a_visitor_replacing_a_photo_does_not_delete_the_snapshots_file(
        world, as_user, monkeypatch):
    """The ordinary sweep deletes a replaced photo's file. For the demo account
    that file is what the next reset restores, so it has to be kept."""
    calls = []
    import photo_storage
    monkeypatch.setattr(photo_storage, "delete_unused",
                        lambda uid, kept, removed: calls.append((kept, removed)))
    original = [p["url"] for p in world["snapshot"].data["photos"]]
    replaced = [original[0], "https://example.com/new.jpg", original[2]]

    response = as_user(world["account"]).put(
        "/photos/sync", json={"photo_urls": replaced})

    assert response.status_code == 200, response.text
    kept, removed = calls[-1]
    assert set(original) <= set(kept)
    assert original[1] not in removed


class TestTheDemoSaysYesBack:
    """Demo profiles never answer on their own, so a visitor would stop at
    "Waiting for Danai" and never see the handle exchange the app is built
    around. Confirming as the demo account completes it at once."""

    def _match(self, db, a, b):
        match = models.Matches(user_a_id=a.id, user_b_id=b.id)
        db.add(match)
        db.flush()
        return match

    def test_sharing_with_a_demo_profile_reveals_at_once(self, db, world, as_user):
        account, danai = world["account"], world["danai"]
        #the visitor completed the match by liking back, which makes them
        #user_a - the side allowed to answer first (see record_swipe)
        match = self._match(db, account, danai)

        body = as_user(account).post(f"/matches/{match.id}/confirm").json()

        assert body["revealed"] is True
        assert body["instagram_handle"] == danai.instagram_handle
        db.refresh(match)
        assert match.a_confirmed_at is not None and match.b_confirmed_at is not None

    def test_real_people_still_wait_for_each_other(self, db, make_user, as_user):
        me, them = make_user(name="Me"), make_user(name="Them")
        match = self._match(db, me, them)

        body = as_user(me).post(f"/matches/{match.id}/confirm").json()

        assert body["revealed"] is False
        assert body["instagram_handle"] is None
        db.refresh(match)
        assert match.b_confirmed_at is None
