"""Signing up, reading yourself, editing yourself, and leaving.

THE SIGNUP CHECK IS THE ONLY THING MAKING THIS A STUDENT APP. It reads the
email out of the VERIFIED token, never out of the body, which is what stops
anyone registering with a university address they do not own. A test here is
worth more than it looks: the rule is three lines and deleting it would break
nothing visible.
"""

import datetime


class TestSigningUp:
    def test_a_university_email_gets_an_account(self, as_signup):
        response = as_signup("uid-new", "someone@uom.edu.gr").post(
            "/users/", json={"name": "Someone"}
        )
        assert response.status_code == 200, response.text
        assert response.json()["name"] == "Someone"

    def test_the_university_is_derived_from_the_email(self, as_signup):
        response = as_signup("uid-new", "iis24111@uom.edu.gr").post(
            "/users/", json={"name": "Someone"}
        )
        #not sent by the client, and the app cannot change it afterwards
        assert response.json()["university"] == "University of Macedonia"

    def test_a_client_cannot_choose_its_own_university(self, as_signup):
        response = as_signup("uid-new", "someone@uom.edu.gr").post(
            "/users/", json={"name": "Someone", "university": "Harvard"}
        )
        assert response.json()["university"] == "University of Macedonia"

    def test_a_gmail_address_is_refused(self, as_signup):
        response = as_signup("uid-new", "someone@gmail.com").post(
            "/users/", json={"name": "Someone"}
        )
        assert response.status_code == 403

    def test_no_email_in_the_token_is_refused(self, as_signup):
        #the Admin SDK lookup is the fallback, and in a test it cannot
        #succeed - which is the right outcome: no provable email, no account
        response = as_signup("uid-new", None).post(
            "/users/", json={"name": "Someone"}
        )
        assert response.status_code == 403

    def test_a_new_account_starts_with_settings(self, as_signup, db):
        from database import models

        as_signup("uid-new", "someone@uom.edu.gr").post(
            "/users/", json={"name": "Someone"}
        )
        user = db.query(models.User).filter_by(firebase_uid="uid-new").first()
        #the app reads settings on every launch; a missing row would 404 it
        assert user.settings is not None


class TestReadingYourself:
    def test_your_own_row_comes_back(self, as_user, make_user):
        me = make_user(name="Me", handle="my_handle")
        body = as_user(me).get("/users/me").json()
        assert body["name"] == "Me"
        assert body["instagram_handle"] == "my_handle"

    def test_a_token_with_no_row_is_a_404(self, as_signup):
        #a deleted or banned account still has a valid token for up to an
        #hour, and the app treats this 404 as "sign out"
        assert as_signup("uid-ghost", "ghost@uom.edu.gr").get("/users/me").status_code == 404

    def test_photo_urls_come_back_in_order(self, as_user, make_user):
        me = make_user(name="Me", photos=3)
        urls = as_user(me).get("/users/me").json()["photo_urls"]
        assert len(urls) == 3
        #photo 0 is the profile picture, so order is not cosmetic
        assert urls == sorted(urls, key=lambda u: int(u.rsplit("_", 1)[1][0]))


class TestEditingYourself:
    def test_one_field_changes_and_the_rest_do_not(self, as_user, make_user):
        me = make_user(name="Me", handle="my_handle")
        as_user(me).patch("/users/me", json={"city": "Thessaloniki"})

        body = as_user(me).get("/users/me").json()
        assert body["city"] == "Thessaloniki"
        assert body["name"] == "Me"
        assert body["instagram_handle"] == "my_handle"

    def test_an_empty_string_clears_a_field(self, as_user, make_user):
        #THE APP CLEARS BY SENDING "", because a null would be dropped by
        #exclude_unset and read as "leave it alone"
        me = make_user(name="Me", city="Patras")
        as_user(me).patch("/users/me", json={"city": ""})
        assert as_user(me).get("/users/me").json()["city"] is None

    def test_the_university_cannot_be_patched(self, as_user, make_user):
        me = make_user(name="Me")
        as_user(me).patch("/users/me", json={"university": "Harvard"})
        #dropped rather than refused, so an older build that still sends it
        #keeps working
        assert as_user(me).get("/users/me").json()["university"] == "University of Macedonia"

    def test_a_pasted_instagram_link_becomes_a_handle(self, as_user, make_user):
        me = make_user(name="Me")
        as_user(me).patch(
            "/users/me",
            json={"instagram_handle": "https://www.instagram.com/maria.pap/?igsh=XYZ"},
        )
        assert as_user(me).get("/users/me").json()["instagram_handle"] == "maria.pap"

    def test_a_handle_that_cannot_be_one_is_refused(self, as_user, make_user):
        me = make_user(name="Me", handle="my_handle")
        response = as_user(me).patch("/users/me", json={"instagram_handle": "maria pap"})
        assert response.status_code == 422
        #and the old one survives: a refused edit must not clear it
        assert as_user(me).get("/users/me").json()["instagram_handle"] == "my_handle"

    def test_the_handle_cannot_be_emptied(self, as_user, make_user):
        #there is no Clear button, and an empty handle is an account that
        #cannot match
        me = make_user(name="Me", handle="my_handle")
        assert as_user(me).patch(
            "/users/me", json={"instagram_handle": ""}
        ).status_code == 422

    def test_a_null_array_means_nothing_picked(self, as_user, make_user):
        #the columns are NOT NULL, so an explicit null would be a 500
        me = make_user(name="Me", interest_tags=["Jazz"])
        as_user(me).patch("/users/me", json={"interest_tags": None})
        assert as_user(me).get("/users/me").json()["interest_tags"] == []

    def test_a_bio_over_the_limit_is_refused(self, as_user, make_user):
        me = make_user(name="Me")
        response = as_user(me).patch("/users/me", json={"bio": "x" * 301})
        assert response.status_code == 422

    def test_tags_round_trip(self, as_user, make_user):
        me = make_user(name="Me")
        as_user(me).patch(
            "/users/me",
            json={"interest_tags": ["Jazz", "Hiking"], "trait_tags": ["Calm"]},
        )
        body = as_user(me).get("/users/me").json()
        assert body["interest_tags"] == ["Jazz", "Hiking"]
        assert body["trait_tags"] == ["Calm"]


class TestSettings:
    def test_they_come_back(self, as_signup, db):
        as_signup("uid-new", "someone@uom.edu.gr").post(
            "/users/", json={"name": "Someone"}
        )
        body = as_signup("uid-new", "someone@uom.edu.gr").get("/users/settings").json()
        assert "is_dark_mode" in body

    def test_a_new_account_starts_in_english(self, as_signup):
        #THE DEFAULT IS A PRODUCT DECISION, so it gets a test rather than
        #living only in a keyword argument. FoitiFinder is shown to recruiters
        #as well as to Greek students, and a first launch in Greek is one a
        #non-Greek reader cannot navigate out of - the setting that would fix
        #it is itself labelled in Greek.
        #
        #AND IT GUARDS A DISAGREEMENT THAT ALREADY EXISTED: models.Settings
        #declares default="en" on the column while routers/users.py passed
        #'el' explicitly. Only the explicit one ever ran, so the column default
        #was false documentation nobody could see. This asserts the value a
        #real signup actually receives, which is the only one that matters.
        client = as_signup("uid-new", "someone@uom.edu.gr")
        client.post("/users/", json={"name": "Someone"})

        assert client.get("/users/settings").json()["language"] == "en"

    def test_one_can_be_changed(self, as_signup):
        client = as_signup("uid-new", "someone@uom.edu.gr")
        client.post("/users/", json={"name": "Someone"})

        client.patch("/users/settings", json={"language": "el"})
        assert client.get("/users/settings").json()["language"] == "el"

    def test_a_user_with_no_settings_row_is_a_404(self, as_user, make_user):
        #make_user does not create settings, which is exactly the broken state
        #worth answering clearly
        me = make_user(name="Me")
        assert as_user(me).patch(
            "/users/settings", json={"language": "el"}
        ).status_code == 404


class TestDatePreferencesAreOneAnswer:
    """The four "what do you want?" preferences take one answer, or none.

    They used to take several, which is how somebody could want a partner
    looking for "something casual" and "something serious" at the same time.
    """

    def test_one_answer_is_kept(self, as_user, make_user):
        me = make_user(name="Me")
        as_user(me).patch("/users/me",
                          json={"preferred_dating_intention": ["Something serious"]})

        body = as_user(me).get("/users/me").json()
        assert body["preferred_dating_intention"] == ["Something serious"]

    def test_two_answers_are_refused(self, as_user, make_user):
        #A RULE, NOT A HABIT OF ONE CLIENT: the app only ever sends one, and
        #this is what stops anything else sending two
        me = make_user(name="Me")
        response = as_user(me).patch(
            "/users/me",
            json={"preferred_smoking": ["Never", "Yes"]},
        )
        assert response.status_code == 422

    def test_and_a_refused_edit_leaves_the_old_answer(self, as_user, make_user):
        me = make_user(name="Me")
        as_user(me).patch("/users/me", json={"preferred_kids": ["I want kids"]})
        as_user(me).patch("/users/me",
                          json={"preferred_kids": ["I want kids", "I don't want kids"]})

        assert as_user(me).get("/users/me").json()["preferred_kids"] == ["I want kids"]

    def test_no_answer_still_means_no_preference(self, as_user, make_user):
        me = make_user(name="Me")
        as_user(me).patch("/users/me", json={"preferred_alcohol": ["Never"]})
        as_user(me).patch("/users/me", json={"preferred_alcohol": []})

        assert as_user(me).get("/users/me").json()["preferred_alcohol"] == []


class TestSetupProgress:
    """users.setup_details_done: where a half-finished setup picks up again.

    THE ONLY SETUP STEP THE ROW COULD NOT OTHERWISE DESCRIBE. Every question
    on the profile-details screen is optional, so a user who walked past all
    of them and one who never reached the screen look identical - and a user
    who closed the app there was sent back to the age step on the next launch.
    """

    def test_a_new_account_has_not_passed_it(self, as_signup):
        client = as_signup("uid-new", "someone@uom.edu.gr")
        client.post("/users/", json={"name": "Someone"})

        assert client.get("/users/me").json()["setup_details_done"] is False

    def test_passing_it_is_remembered(self, as_signup):
        #THE WHOLE POINT: written as the screen is left, read back on the
        #next launch, so the app resumes on the step after it
        client = as_signup("uid-new", "someone@uom.edu.gr")
        client.post("/users/", json={"name": "Someone"})

        client.patch("/users/me", json={"setup_details_done": True})

        assert client.get("/users/me").json()["setup_details_done"] is True

    def test_signing_up_cannot_claim_it(self, as_signup):
        #NOT ON UserBase, so the create body has no such field to send. A
        #progress flag a request could set at birth is one that eventually
        #gets trusted for something it was never meant to mean.
        client = as_signup("uid-new", "someone@uom.edu.gr")
        client.post("/users/", json={"name": "Someone",
                                     "setup_details_done": True})

        assert client.get("/users/me").json()["setup_details_done"] is False

    def test_an_explicit_null_is_ignored(self, as_signup):
        #the column is NOT NULL, so passing a null straight through would be
        #a 500 from the database rather than a no-op
        client = as_signup("uid-new", "someone@uom.edu.gr")
        client.post("/users/", json={"name": "Someone"})
        client.patch("/users/me", json={"setup_details_done": True})

        response = client.patch("/users/me", json={"setup_details_done": None})

        assert response.status_code == 200
        assert client.get("/users/me").json()["setup_details_done"] is True


class TestBeingSeen:
    """users.last_active, and the endpoint that writes it.

    IT USED TO BE A FIRESTORE FIELD, written by the client beside its push
    token, and nothing ever read it - because the one place it was wanted is
    the feed's ORDER BY, and no SQL can see into Firestore. Ranking an active
    account above a dormant one is the biggest single thing the deck can do
    for a small user base, and it was unreachable.

    NOTHING ORDERS BY IT YET. The column and its writer land first so the
    history exists by the time the ranking work needs it: a column added on
    the same day it starts being sorted on has no data in it worth sorting.
    """

    def test_a_new_account_counts_as_active(self, make_user):
        #NOT NULL ON INSERT, deliberately. Null is the honest value for "never
        #seen", but a signup has just been seen by definition, and sorting
        #nulls last would bury exactly the people who need to be found.
        me = make_user(name="Me")
        assert me.last_active is not None

    def test_opening_the_app_moves_it(self, db, as_user, make_user):
        import datetime

        me = make_user(name="Me")
        me.last_active = (datetime.datetime.now(datetime.timezone.utc)
                          - datetime.timedelta(days=30))
        db.flush()
        stale = me.last_active

        assert as_user(me).post("/users/me/active").status_code == 200

        db.expire_all()
        assert me.last_active > stale

    def test_it_takes_no_body_and_identifies_by_token(
        self, db, as_user, make_user
    ):
        """THE UID NEVER COMES FROM A REQUEST. Same rule as everywhere else:
        a body carrying somebody else's uid would let any client mark any
        account active, which is a cheap way to float yourself up a ranking
        that is about to start reading this column.
        """
        me, other = make_user(name="Me"), make_user(name="Other")
        before = other.last_active

        as_user(me).post("/users/me/active",
                         json={"uid": other.firebase_uid, "user_id": other.id})

        db.expire_all()
        assert other.last_active == before

    def test_an_account_that_does_not_exist_yet_is_not_an_error(self, client):
        """A verified token with no users row - a signup part way through
        setup - calls this on launch. 404 would put an error in the client's
        log for something that is not wrong and that it cannot act on.
        """
        assert client.post("/users/me/active").status_code == 200


class TestLeaving:
    def test_the_account_goes_and_takes_its_data_with_it(
        self, as_user, make_user, swipe, db
    ):
        from database import models

        me = make_user(name="Me", photos=2)
        other = make_user(name="Other")
        swipe(me, other, "like")
        my_id = me.id

        assert as_user(me).delete("/users/me").status_code == 200

        assert db.query(models.User).filter_by(id=my_id).first() is None
        #CASCADE, not orphans: a photo or a swipe belonging to nobody would
        #still be joined onto by the feed and the likes page
        assert db.query(models.Photos).filter_by(user_id=my_id).count() == 0
        assert db.query(models.UserSwipes).filter_by(user_id=my_id).count() == 0

    def test_deleting_twice_is_a_404(self, as_user, make_user):
        me = make_user(name="Me")
        client = as_user(me)
        assert client.delete("/users/me").status_code == 200
        assert client.delete("/users/me").status_code == 404

    def test_a_deleted_account_takes_its_matches(
        self, as_user, make_user, swipe, db
    ):
        from database import models

        me, other = make_user(name="Me"), make_user(name="Other")
        swipe(other, me, "like")
        as_user(me).post("/swipes", json={"target_id": other.id, "action": "like"})
        assert db.query(models.Matches).count() == 1

        as_user(me).delete("/users/me")
        #a match with a missing side is not a match
        assert db.query(models.Matches).count() == 0


class TestHealth:
    def test_it_needs_no_token(self, client):
        #the only unauthenticated endpoint, for Render's health check
        assert client.get("/health").status_code == 200


class TestYouHaveToBeOldEnough:
    """18, checked on the way in and on the way through.

    WHAT THIS CATCHES IS NARROW, and worth being clear about: the app's date
    picker will not offer an under-age date, so an honest user cannot send one
    and a dishonest one sends a date they invented - which passes, because
    nothing verifies a birthday against anything. It refuses a truthful claim,
    which is the only kind it can see.

    IT IS STILL WORTH HAVING for two reasons that are not about catching
    anybody. The column comes to mean something - "no account was created or
    edited into being under 18" is then a fact rather than a hope, which is
    what you lean on when an underage report arrives and you read the stored
    date. And the picker's cap is one line in one widget with nothing testing
    it; this is what survives that being refactored away.

    A UNIVERSITY EMAIL DOES NOT COVER IT. Greek students sit Panhellenic exams
    at the end of Lyceum and enrol in September, so anybody born late in the
    year starts at 17 and turns 18 during the first semester. A valid
    university address is entirely consistent with being under age.
    """

    def days_old(self, years, days=0):
        import datetime

        today = datetime.date.today()
        try:
            birthday = today.replace(year=today.year - years)
        except ValueError:
            birthday = today.replace(year=today.year - years, day=28)
        return birthday + datetime.timedelta(days=days)

    def test_signing_up_under_age_is_refused(self, as_signup):
        response = as_signup("uid-fresh", "fresh@uoa.gr").post("/users", json={
            "name": "Young",
            "birthday": self.days_old(17).isoformat(),
        })
        assert response.status_code == 422

    def test_and_no_row_is_left_behind(self, db, as_signup):
        from database import models

        before = db.query(models.User).count()
        as_signup("uid-fresh", "fresh@uoa.gr").post("/users", json={
            "name": "Young",
            "birthday": self.days_old(17).isoformat(),
        })
        assert db.query(models.User).count() == before

    def test_exactly_eighteen_today_is_allowed(self, as_signup):
        #AN OFF-BY-ONE HERE LOCKS OUT SOMEBODY ON THEIR BIRTHDAY, which is
        #the one day they are most likely to be signing up.
        response = as_signup("uid-fresh", "fresh@uoa.gr").post("/users", json={
            "name": "JustOldEnough",
            "birthday": self.days_old(18).isoformat(),
        })
        assert response.status_code == 200

    def test_a_day_short_of_eighteen_is_not(self, as_signup):
        response = as_signup("uid-fresh", "fresh@uoa.gr").post("/users", json={
            "name": "NearlyThere",
            "birthday": self.days_old(18, days=1).isoformat(),
        })
        assert response.status_code == 422

    def test_no_birthday_at_all_is_allowed(self, as_signup):
        #the row is created at registration and the birthday is asked for on
        #the setup page afterwards, so an absent one is an unfinished profile
        #rather than a young user - SetupWrapper is what makes it arrive
        response = as_signup("uid-fresh", "fresh@uoa.gr").post("/users", json={
            "name": "NotFinishedYet",
        })
        assert response.status_code == 200

    def test_it_cannot_be_edited_down_afterwards(self, as_user, make_user):
        """THE SECOND DOOR, and the reason a check at signup is not enough.

        Account settings lets somebody change their birthday after signing
        up, so a guard only on creation is one somebody walks around by
        editing.
        """
        alice = make_user(name="Alice")
        response = as_user(alice).patch("/users/me", json={
            "birthday": self.days_old(16).isoformat(),
        })
        assert response.status_code == 422

    def test_and_the_stored_one_is_untouched(self, db, as_user, make_user):
        from database import models

        alice = make_user(name="Alice")
        before = db.query(models.User).filter_by(id=alice.id).one().birthday
        as_user(alice).patch("/users/me", json={
            "birthday": self.days_old(16).isoformat(),
        })
        db.expire_all()
        assert db.query(models.User).filter_by(id=alice.id).one().birthday == before

    def test_a_legitimate_correction_still_works(self, as_user, make_user):
        #a typo in a birthday is a real thing to want to fix, so the check
        #must not make the field read-only
        alice = make_user(name="Alice")
        response = as_user(alice).patch("/users/me", json={
            "birthday": self.days_old(25).isoformat(),
        })
        assert response.status_code == 200

    def test_editing_something_else_does_not_need_a_birthday(
        self, as_user, make_user
    ):
        #exclude_unset means an absent key is "leave it alone", so the check
        #must only fire when a birthday is actually being sent
        alice = make_user(name="Alice")
        response = as_user(alice).patch("/users/me", json={"bio": "hello"})
        assert response.status_code == 200
