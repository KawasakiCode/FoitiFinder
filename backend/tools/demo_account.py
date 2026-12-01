"""Build the demo world recruiters log in to, or save a new state for it.

The app is shown through ONE shared login. demo_world.py puts that account
back to a saved snapshot every time somebody signs in to it, so nothing one
visitor does is waiting for the next. This script creates everything that
reset works from:

    the Firebase login     email verified, so the app goes straight in
    the account's photos   copied from demo/<face>/ in Storage into the
                           account's own gallery, where /photos/sync accepts
                           them (a visitor reordering photos must work)
    the account row        a finished profile, is_demo
    the demo profiles      one per other folder under demo/ in Storage, is_demo,
                           so real users never see them and they never see
                           real users
    the snapshot           the account as built here, plus who has already
                           liked it - so a visitor's first right swipe on one
                           of them is an instant match

and then applies the snapshot once. Safe to run again: it updates in place.

    cd backend
    .\\venv\\Scripts\\python.exe tools\\demo_account.py --email you@example.com
    .\\venv\\Scripts\\python.exe tools\\demo_account.py --email you@example.com --production

A NEW LOGIN GETS A GENERATED PASSWORD, printed once. An existing one keeps its
password unless you pass --password.

    .\\venv\\Scripts\\python.exe tools\\demo_account.py --email you@example.com --capture

--capture saves the account AS IT IS NOW as the state to return to - for when
you have edited the demo profile in the app and want visitors to see that.
Nothing else is touched.

The faces come from tools/demo_photos.py, which uploads them under demo/.
"""

from __future__ import annotations

import argparse
import datetime
import os
import secrets
import string
import sys
import uuid

BACKEND = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BACKEND)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import seed_local  # noqa: E402  (its database guard, reused as is)
import firebase_app  # noqa: E402,F401  (imported for its initialisation)
from firebase_admin import auth, storage  # noqa: E402

import demo_world  # noqa: E402
from database import models  # noqa: E402
from database.database import SessionLocal  # noqa: E402
from demo_photos import readable_url  # noqa: E402

#the face the demo account wears; every other folder under demo/ is somebody
#in its deck
ACCOUNT_FACE = "Nikos"

#WHO IS ALREADY WAITING ON THE VISITOR. Whoever exists of these gets the
#swipe; a missing name is skipped.
LIKED_BY = [("Danai", "like"), ("Katerina", "super_like")]

TODAY = datetime.date.today()


def born(age: int, days: int = 40) -> datetime.date:
    return TODAY.replace(year=TODAY.year - age) - datetime.timedelta(days=days)


#THE ACCOUNT'S OWN PROFILE, as every visitor first sees it. The bio says what
#the account is, because a recruiter opening "their" profile should not have
#to guess why it already has a name and a face.
ACCOUNT_PROFILE = dict(
    name="Nikos",
    #'Male', not 'Man': the stored value, which preference_to_genders matches
    gender="Male",
    birthday=born(23),
    height_cm=181,
    city="Thessaloniki",
    university="University of Macedonia",
    major="Applied Informatics",
    is_currently_studying=True,
    job=None,
    bio=("This is the FoitiFinder demo account. Change anything you like - "
         "it all resets the next time someone logs in."),
    instagram_handle="foitifinder.demo",
    preferred_gender="Women",
    min_age_range=18,
    max_age_range=35,
    min_height_preference=None,
    max_height_preference=None,
    has_finished_set_up=True,
    setup_details_done=True,
    has_photos=True,
    alcohol="Sometimes",
    smoking="Never",
    dating_intention="Something serious",
    kids="I'm open to kids",
    religion="Agnostic",
    political_view=None,
    sexual_orientation="Straight",
    pronouns="he/him",
    interest_tags=["Travel", "Coffee", "Photography", "Hiking", "Cooking"],
    trait_tags=["Curious", "Optimistic", "Witty"],
    languages_spoken=["Greek", "English"],
    preferred_languages=[],
)

ACCOUNT_SETTINGS = dict(is_dark_mode=True, is_match_notifications_on=True,
                        language="en")

#THE PEOPLE IN THE DECK, by their folder name under demo/. Fixed rather than
#random so every visitor meets the same people. A folder not listed here still
#gets a profile, from DEFAULT_PERSON.
PEOPLE = {
    "Danai": dict(age=23, height_cm=165, city="Thessaloniki",
                  university="Aristotle University of Thessaloniki",
                  major="Biology", job=None,
                  bio="Lab coat by day, film camera by night. Looking for "
                      "someone to get lost in Ano Poli with.",
                  alcohol="Sometimes", smoking="Never",
                  dating_intention="Something serious",
                  kids="I'm open to kids", religion="Christian",
                  political_view="Progressive",
                  sexual_orientation="Straight", pronouns="she/her",
                  interest_tags=["Photography", "Coffee", "Hiking", "Reading"],
                  trait_tags=["Curious", "Calm"],
                  languages_spoken=["Greek", "English", "French"]),
    "Katerina": dict(age=21, height_cm=171, city="Athens",
                     university="University of Athens", major="Philosophy",
                     job="Barista",
                     bio="I will argue about Plato and lose on purpose if "
                         "you make good coffee.",
                     alcohol="Yes", smoking="Sometimes",
                     dating_intention="Still figuring it out",
                     kids="Still figuring it out", religion="Atheist",
                     political_view="Left-Leaning",
                     sexual_orientation="Bisexual", pronouns="she/they",
                     interest_tags=["Jazz", "Coffee", "Reading", "Travel"],
                     trait_tags=["Witty", "Night owl", "Adventurous"],
                     languages_spoken=["Greek", "English"]),
    "Eleni": dict(age=24, height_cm=162, city="Patras",
                  university="University of Patras",
                  major="Civil Engineering", job="Intern at a design studio",
                  bio="Bridges, bouldering and too many houseplants.",
                  alcohol="Sometimes", smoking="Never",
                  dating_intention="Something serious",
                  kids="I want kids", religion=None, political_view=None,
                  sexual_orientation="Straight", pronouns="she/her",
                  interest_tags=["Running", "Hiking", "Cats", "Cooking"],
                  trait_tags=["Early bird", "Optimistic"],
                  languages_spoken=["Greek", "English", "German"]),
    "Sofia": dict(age=20, height_cm=166, city="Heraklion",
                  university="University of Crete", major="Biology",
                  job=None,
                  bio="Board game cafe regular. I will teach you the rules "
                      "and then show no mercy.",
                  alcohol="Sometimes", smoking="Never",
                  dating_intention="Something casual",
                  kids="I don't want kids", religion="Spiritual",
                  political_view="Apolitical",
                  sexual_orientation="Bisexual", pronouns="she/her",
                  interest_tags=["Gaming", "Coffee", "Reading", "Dogs"],
                  trait_tags=["Witty", "INTJ"],
                  languages_spoken=["Greek", "English", "Italian"]),
    "Ioanna": dict(age=22, height_cm=160, city="Thessaloniki",
                   university="University of Macedonia",
                   major="Applied Informatics", job=None,
                   bio="Programmer by day, potter by night. Every mug I own "
                       "is slightly lopsided and I love them all.",
                   alcohol="Never", smoking="Never",
                   dating_intention="Something serious",
                   kids="I'm open to kids", religion=None,
                   political_view="Liberal",
                   sexual_orientation="Straight", pronouns="she/her",
                   interest_tags=["Cooking", "Coffee", "Cats", "Reading"],
                   trait_tags=["Calm", "Curious"],
                   languages_spoken=["Greek", "English"]),
}

DEFAULT_PERSON = dict(age=22, height_cm=168, city="Athens",
                      university="University of Athens", major="Biology",
                      job=None, bio="Here for the demo.",
                      alcohol="Sometimes", smoking="Never",
                      dating_intention="Still figuring it out",
                      kids="Still figuring it out", religion=None,
                      political_view=None, sexual_orientation=None,
                      pronouns="she/her", interest_tags=["Travel", "Coffee"],
                      trait_tags=["Curious"], languages_spoken=["Greek"])


def generated_password() -> str:
    alphabet = string.ascii_letters + string.digits
    return "Demo-" + "".join(secrets.choice(alphabet) for _ in range(14))


def ensure_login(email: str, password: str | None) -> tuple[str, str | None]:
    """The Firebase login, verified. Returns (uid, password if it was set)."""
    try:
        user = auth.get_user_by_email(email)
    except auth.UserNotFoundError:
        password = password or generated_password()
        user = auth.create_user(email=email, password=password,
                                email_verified=True, display_name="Demo")
        print(f"created the Firebase login for {email}")
        return user.uid, password
    updates = {"email_verified": True}
    if password:
        updates["password"] = password
    auth.update_user(user.uid, **updates)
    print(f"the Firebase login for {email} exists"
          + (" - password changed" if password else " - password unchanged"))
    return user.uid, password


def faces(bucket) -> dict[str, list]:
    """{folder name: [blobs in filename order]} under demo/."""
    found: dict[str, list] = {}
    for blob in bucket.list_blobs(prefix="demo/"):
        parts = blob.name.split("/")
        if len(parts) == 3 and parts[2]:
            found.setdefault(parts[1], []).append(blob)
    for blobs in found.values():
        blobs.sort(key=lambda b: b.name)
    return found


def copy_into_gallery(bucket, uid: str, blobs) -> list[str]:
    """The account's photos as gallery objects with download URLs.

    THE GALLERY, NOT demo/. /photos/sync only accepts the caller's own
    users/<uid>/gallery/ download URLs, so a visitor reordering or keeping
    these photos in Edit Profile would be refused if they pointed anywhere
    else. Existing copies are reused, token and all.
    """
    urls = []
    for index, source in enumerate(blobs):
        extension = os.path.splitext(source.name)[1] or ".jpg"
        name = f"users/{uid}/gallery/demo-{index}{extension}"
        target = bucket.get_blob(name)
        if target is None:
            target = bucket.copy_blob(source, bucket, name)
            #a fresh token, not the source's: the copy is the account's own
            target.metadata = {"firebaseStorageDownloadTokens": str(uuid.uuid4())}
            target.patch()
        urls.append(readable_url(target))
    return urls


def upsert_person(db, name: str, photo_urls: list[str]) -> models.User:
    details = dict(DEFAULT_PERSON, **PEOPLE.get(name, {}))
    age = details.pop("age")
    uid = f"demo-{name.lower()}"
    person = db.query(models.User).filter(models.User.firebase_uid == uid).first()
    if person is None:
        person = models.User(firebase_uid=uid)
        db.add(person)
    for key, value in details.items():
        setattr(person, key, value)
    person.name = name
    person.gender = "Female"
    person.birthday = born(age)
    person.instagram_handle = f"demo.{name.lower()}.foitifinder"
    person.preferred_gender = "Everyone"
    person.min_age_range, person.max_age_range = 18, 35
    person.preferred_languages = []
    person.has_finished_set_up = True
    person.setup_details_done = True
    person.has_photos = True
    person.is_demo = True
    db.flush()

    if db.query(models.Settings).filter(
            models.Settings.user_id == person.id).first() is None:
        db.add(models.Settings(user_id=person.id, is_dark_mode=True,
                               is_match_notifications_on=False, language="en"))

    #TOPPED UP TO THREE WITH SCENERY, as the seeder does: the profile page is
    #built around three photos, and another face would make one person two
    urls = list(photo_urls)
    while len(urls) < 3:
        urls.append(f"https://picsum.photos/seed/demo_{name}_{len(urls)}/600/900")
    db.query(models.Photos).filter(models.Photos.user_id == person.id).delete()
    for order, url in enumerate(urls):
        db.add(models.Photos(user_id=person.id, photo_url=url,
                             display_order=order,
                             #NO CAPTIONS. The top-up photos are
                             #whatever picsum returns, and a fixed
                             #caption on an unknown picture reads
                             #wrong as often as right.
                             story=None))
    return person


def save_snapshot(db, account, liked_by) -> models.DemoSnapshot:
    data = demo_world.build_snapshot(db, account, liked_by)
    snapshot = db.query(models.DemoSnapshot).filter(
        models.DemoSnapshot.user_id == account.id).first()
    if snapshot is None:
        snapshot = models.DemoSnapshot(user_id=account.id, data=data)
        db.add(snapshot)
    else:
        snapshot.data = data
    db.flush()
    return snapshot


def capture(db, uid: str) -> None:
    account = db.query(models.User).filter(
        models.User.firebase_uid == uid, models.User.is_demo.is_(True)).first()
    if account is None:
        sys.exit("no demo account in this database - build it first")
    old = db.query(models.DemoSnapshot).filter(
        models.DemoSnapshot.user_id == account.id).first()
    liked_by = old.data.get("liked_by", []) if old else []
    save_snapshot(db, account, liked_by)
    db.commit()
    print("saved the demo account as it is now; visitors will start from this")


def build(db, uid: str, bucket) -> None:
    found = faces(bucket)
    if ACCOUNT_FACE not in found:
        sys.exit(f"no demo/{ACCOUNT_FACE}/ in Storage - run tools/demo_photos.py")

    people = {}
    for name, blobs in sorted(found.items()):
        if name == ACCOUNT_FACE:
            continue
        people[name] = upsert_person(
            db, name, [readable_url(b) for b in blobs])
    print("demo profiles:", ", ".join(people) or "none")

    account = db.query(models.User).filter(models.User.firebase_uid == uid).first()
    if account is None:
        account = models.User(firebase_uid=uid)
        db.add(account)
    for key, value in ACCOUNT_PROFILE.items():
        setattr(account, key, value)
    account.is_demo = True
    db.flush()

    settings = db.query(models.Settings).filter(
        models.Settings.user_id == account.id).first()
    if settings is None:
        settings = models.Settings(user_id=account.id)
        db.add(settings)
    for key, value in ACCOUNT_SETTINGS.items():
        setattr(settings, key, value)

    photo_urls = copy_into_gallery(bucket, uid, found[ACCOUNT_FACE])
    db.query(models.Photos).filter(models.Photos.user_id == account.id).delete()
    for order, url in enumerate(photo_urls):
        db.add(models.Photos(user_id=account.id, photo_url=url,
                             display_order=order))
    db.flush()

    liked_by = [{"firebase_uid": people[name].firebase_uid, "action": action}
                for name, action in LIKED_BY if name in people]
    snapshot = save_snapshot(db, account, liked_by)
    demo_world.reset(db, account, snapshot)
    db.commit()
    demo_world.after_reset(uid, snapshot.data, bucket=bucket)
    print(f"demo account ready: id={account.id}, {len(photo_urls)} photos, "
          f"liked by {', '.join(n for n, _ in LIKED_BY if n in people)}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--email", required=True,
                        help="the demo login's email - an address you control")
    parser.add_argument("--password", help="set this password on the login")
    parser.add_argument("--capture", action="store_true",
                        help="save the account as it is now as the reset state")
    parser.add_argument("--production", action="store_true",
                        help="allow a non-local DATABASE_URL")
    args = parser.parse_args()

    seed_local.guard_target(allow_production=args.production)

    db = SessionLocal()
    try:
        if args.capture:
            capture(db, auth.get_user_by_email(args.email).uid)
            return
        uid, password = ensure_login(args.email, args.password)
        #BEFORE THE BUILD, which can still fail (no faces in Storage, say) -
        #a password set and never shown is a login nobody can use
        if password:
            print(f"\nlogin: {args.email}\npassword: {password}\n"
                  "(shown once - keep it somewhere safe)\n")
        build(db, uid, storage.bucket())
    finally:
        db.close()


if __name__ == "__main__":
    main()
