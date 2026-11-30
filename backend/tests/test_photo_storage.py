"""A removed photo's file is deleted, not just its row.

THE BUG. /photos/sync replaced the rows and never touched Storage, so a
replaced photo's file stayed - and its old download URL still served it
(found in the emulator run: HTTP 200 for a photo the user had replaced).

The fakes record deletes and nothing else, as in test_account_deletion: what
matters is which files are reached.
"""

import datetime

import photo_storage
from photo_urls import download_url_base

UID = "u1"
BUCKET = "test-bucket"
NOW = datetime.datetime(2026, 11, 30, 12, 0, tzinfo=datetime.timezone.utc)
OLD = NOW - datetime.timedelta(days=1)
JUST_NOW = NOW - datetime.timedelta(minutes=1)


class FakeBlob:
    def __init__(self, bucket, name, created):
        self._bucket = bucket
        self.name = name
        self.time_created = created

    def delete(self):
        self._bucket.deleted.append(self.name)


class FakeBucket:
    name = BUCKET

    def __init__(self, files):
        #files: {object name: time created}
        self._files = files
        self.deleted = []
        self.prefixes = []

    def list_blobs(self, prefix):
        self.prefixes.append(prefix)
        return [
            FakeBlob(self, name, created)
            for name, created in self._files.items()
            if name.startswith(prefix)
        ]


def gallery(name):
    return f"users/{UID}/gallery/{name}"


def url(name):
    return download_url_base(BUCKET, gallery(name)) + "?alt=media&token=abc"


def run(files, kept, removed=()):
    bucket = FakeBucket(files)
    photo_storage.delete_unused(
        UID, [url(n) for n in kept], [url(n) for n in removed],
        bucket=bucket, now=NOW,
    )
    return bucket


def test_a_removed_photo_is_deleted():
    bucket = run({gallery("a.jpg"): OLD, gallery("b.jpg"): OLD},
                 kept=["a.jpg"], removed=["b.jpg"])
    assert bucket.deleted == [gallery("b.jpg")]


def test_kept_photos_are_never_deleted():
    bucket = run({gallery(n): OLD for n in ("a.jpg", "b.jpg", "c.jpg")},
                 kept=["a.jpg", "b.jpg", "c.jpg"])
    assert bucket.deleted == []


def test_a_photo_removed_minutes_after_upload_still_goes():
    #it was on the profile, so the user removed it - age does not matter
    bucket = run({gallery("new.jpg"): JUST_NOW}, kept=[], removed=["new.jpg"])
    assert bucket.deleted == [gallery("new.jpg")]


def test_a_fresh_upload_not_yet_synced_is_left_alone():
    #uploaded, sync on its way: deleting it would break the photo it becomes
    bucket = run({gallery("a.jpg"): OLD, gallery("inflight.jpg"): JUST_NOW},
                 kept=["a.jpg"])
    assert bucket.deleted == []


def test_an_old_abandoned_upload_is_swept():
    #a save that failed halfway left this behind and nothing points at it
    bucket = run({gallery("a.jpg"): OLD, gallery("orphan.jpg"): OLD},
                 kept=["a.jpg"])
    assert bucket.deleted == [gallery("orphan.jpg")]


def test_only_this_users_gallery_is_listed():
    bucket = run({gallery("a.jpg"): OLD, "users/someone-else/gallery/x.jpg": OLD},
                 kept=[])
    assert bucket.prefixes == [f"users/{UID}/gallery/"]
    assert "users/someone-else/gallery/x.jpg" not in bucket.deleted


def test_a_name_that_extends_a_kept_one_is_not_mistaken_for_it():
    bucket = run({gallery("a.jpg"): OLD, gallery("a.jpg.bak"): OLD},
                 kept=["a.jpg"])
    assert bucket.deleted == [gallery("a.jpg.bak")]


def test_no_bucket_does_nothing():
    assert photo_storage.delete_unused(UID, [], [], bucket=None) == 0


def test_a_storage_failure_does_not_raise():
    class Broken:
        name = BUCKET

        def list_blobs(self, prefix):
            raise RuntimeError("storage down")

    assert photo_storage.delete_unused(UID, [], [], bucket=Broken(), now=NOW) == 0


class TestTheSyncAsksForIt:
    def test_the_removed_urls_are_handed_over(self, as_user, make_user, monkeypatch):
        calls = []
        monkeypatch.setattr(
            photo_storage, "delete_unused",
            lambda uid, kept, removed: calls.append((uid, kept, sorted(removed))),
        )
        me = make_user(name="Me", photos=0)
        first = [f"https://e.com/{i}.jpg" for i in range(4)]
        as_user(me).put("/photos/sync", json={"photo_urls": first})
        second = [first[3], first[0], "https://e.com/new.jpg"]
        response = as_user(me).put("/photos/sync", json={"photo_urls": second})

        assert response.status_code == 200, response.text
        uid, kept, removed = calls[-1]
        assert uid == me.firebase_uid
        assert kept == second
        assert removed == [first[1], first[2]]
