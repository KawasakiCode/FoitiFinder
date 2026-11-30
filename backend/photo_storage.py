"""Deleting the photo FILES that no photo row uses any more.

THE BUG. /photos/sync replaced the user's photo rows and left Storage alone,
so a removed or replaced photo kept its file - and the file's download URL
kept working for anybody who had ever loaded it. Removing a picture from a
dating profile has to mean it is gone, not that the app stopped linking to it.
Only account deletion (account_deletion.purge) ever removed files.

WHAT IS DELETED. Every file in users/<uid>/gallery/ that none of the kept
photos points at, with one exception:

    A FILE THAT WAS NEVER ON THE PROFILE AND IS STILL NEW is left alone. The
    app uploads to Storage first and calls /photos/sync second, so a file
    whose sync has not arrived yet looks exactly like an abandoned one. Ten
    minutes is far longer than that gap. Abandoned uploads (a save that failed
    halfway) are swept by the next sync after that, or by account deletion.

    A photo that WAS on the profile is deleted at once, however new: the user
    removed it, and that is the case this exists for.

AFTER THE RESPONSE, as a background task. The sync is already committed and is
what the user waits on; a Storage hiccup must not turn a saved profile into an
error. A file that survives a failure here is swept by the next sync.
"""

import datetime

from account_deletion import _DEFAULT, _NotFound, _bucket
from app_logging import logger
from photo_urls import points_at

#how long a file that never appeared on the profile is assumed to be mid-save
UPLOAD_GRACE = datetime.timedelta(minutes=10)

_GALLERY = "users/{uid}/gallery/"


def delete_unused(uid, kept_urls, removed_urls, bucket=_DEFAULT, now=None,
                  grace=UPLOAD_GRACE) -> int:
    """Delete uid's gallery files that no kept photo uses. Returns how many.

    `grace` spares unreferenced files younger than it. The demo reset passes
    zero: there, a photo uploaded a minute ago is exactly what has to go.

    Never raises: see the note at the top on why this runs after the response.
    """
    if bucket is _DEFAULT:
        bucket = _bucket()
    if bucket is None:
        return 0
    now = now or datetime.datetime.now(datetime.timezone.utc)

    deleted = 0
    try:
        for blob in bucket.list_blobs(prefix=_GALLERY.format(uid=uid)):
            if any(points_at(u, bucket.name, blob.name) for u in kept_urls):
                continue
            was_on_profile = any(
                points_at(u, bucket.name, blob.name) for u in removed_urls
            )
            created = blob.time_created
            if not was_on_profile and created and now - created < grace:
                continue
            try:
                blob.delete()
                deleted += 1
            except _NotFound:
                continue
    except Exception:
        logger.exception("photo cleanup failed for uid %s", uid)
    return deleted
