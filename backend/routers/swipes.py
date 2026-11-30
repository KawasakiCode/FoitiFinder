"""Recording a swipe, and noticing when it completes a match."""

import datetime

from sqlalchemy import and_, or_

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

import rate_limit
from auth import current_uid, verified_claims, verified_email_uid
from database import models, schemas
from database.database import get_db

router = APIRouter()

#Two a week, free. Small enough that spending one is a decision.
SUPER_LIKES_PER_WINDOW = 2
SUPER_LIKE_WINDOW_DAYS = 7


def since_days_ago(days: int) -> datetime.datetime:
    """The moment `days` ago, timezone aware: the near edge of the window."""
    return datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=days)

from api_models import SwipeRequest
from app_logging import logger
from firebase_app import firestore_db
from notifications import send_smart_notification

def super_likes_used(db: Session, me: models.User) -> int:
    return db.query(models.UserSwipes).filter(
        models.UserSwipes.user_id == me.id,
        models.UserSwipes.action == "super_like",
        models.UserSwipes.timestamp > since_days_ago(SUPER_LIKE_WINDOW_DAYS),
    ).count()


@router.get("/swipes/super-likes")
def super_likes_left(uid: str = Depends(verified_email_uid),
                     db: Session = Depends(get_db)):
    """How many are left, so the app can stop one being spent it cannot send.

    WITHOUT THIS THE LIMIT ARRIVES TOO LATE. The deck animates a card away and
    registers the swipe afterwards, so a refusal comes back when the card is
    already gone - the user watches a super like leave and is then told it did
    not happen. The count lets the button say no before the gesture starts,
    and the check in record_swipe stays as the backstop for a patched client.
    """
    me = db.query(models.User).filter(models.User.firebase_uid == uid).first()
    if not me:
        raise HTTPException(status_code=404, detail="Current User not found")

    used = super_likes_used(db, me)
    return {
        "left": max(0, SUPER_LIKES_PER_WINDOW - used),
        "per_window": SUPER_LIKES_PER_WINDOW,
        "window_days": SUPER_LIKE_WINDOW_DAYS,
    }


#register a swipe
@router.post("/swipes")
def record_swipe(
    swipe: SwipeRequest,
    #GENEROUS ON PURPOSE. SwipeQueue flushes everything it held offline in one
    #burst, so a real user can legitimately arrive with dozens at once - a
    #limit that caught that would drop swipes, which is the one failure this
    #whole queue exists to prevent.
    uid: str = Depends(rate_limit.per_user("swipes", 120)),
    db: Session = Depends(get_db),
):
    me = db.query(models.User).filter(models.User.firebase_uid == uid).first()
    if not me:
       raise HTTPException(status_code=404, detail="Current User not found")

    #TWO A WEEK, AND THE LIMIT IS WHAT MAKES IT MEAN ANYTHING. A super like
    #tells somebody you liked them before they decide; if everybody could send
    #unlimited ones the badge would say nothing and be worth nothing to spend.
    #
    #409, NOT 429. A 429 is retryable, and SwipeQueue correctly retries those
    #from disk for up to a week - so a refused super like would come back days
    #later and land on somebody the user swiped past long ago. This refusal
    #will not change for days, which is exactly what a non-retryable 4xx means.
    #
    #COUNTED OFF THE CURRENT ROWS, so re-swiping somebody to a pass gives the
    #super like back. Nothing in the app can re-swipe (the deck drops anyone
    #you have decided about), so only a patched client could farm it, and the
    #fix if that ever matters is an immutable log rather than a bigger query.
    if swipe.action == "super_like":
        #this target excluded, so re-sending a super like the client already
        #spent - a queue flush, a double tap - is not counted a second time
        used = db.query(models.UserSwipes).filter(
            models.UserSwipes.user_id == me.id,
            models.UserSwipes.action == "super_like",
            models.UserSwipes.timestamp > since_days_ago(SUPER_LIKE_WINDOW_DAYS),
            models.UserSwipes.target_id != swipe.target_id,
        ).count()
        if used >= SUPER_LIKES_PER_WINDOW:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="No super likes left this week",
            )

    #NOT ACROSS THE DEMO LINE. The deck never offers it, so this only stops a
    #hand-made request: a demo visitor liking a real person, or the reverse.
    #404 is final for SwipeQueue, which drops the swipe rather than retrying.
    target = db.query(models.User).filter(models.User.id == swipe.target_id).first()
    if target is not None and target.is_demo != me.is_demo:
        raise HTTPException(status_code=404, detail="User not found")

    query = db.query(models.UserSwipes).filter(  
        models.UserSwipes.user_id == me.id,
        models.UserSwipes.target_id == swipe.target_id
    )

    existing = query.first()

    is_match = False
    #the row the two of them now share, when this swipe completed one
    match_id = None

    if existing:
        #A REPORT IS FINAL, AND THE QUEUE IS WHY THIS MATTERS. Swipes that
        #could not be delivered are retried later from disk, so a like sent
        #before the report can land after it - and overwriting 'reported' with
        #that like would put the person back in play and, if they had liked
        #back, build a match with somebody the user reported.
        #
        #Answered as success rather than an error: the client is not doing
        #anything wrong, and a 4xx here would make SwipeQueue drop a swipe it
        #was right to send.
        if existing.action == "reported":
            return {"data": False, "match_id": None}

        #only write when the action actually changed (re-swiping the same way
        #is a no-op). datetime is imported as a module, hence datetime.datetime.
        if existing.action != swipe.action:
            query.update({models.UserSwipes.action: swipe.action,
                        models.UserSwipes.timestamp: datetime.datetime.now(datetime.timezone.utc)}, synchronize_session=False)
            db.commit()
    else:
        new_swipe = models.UserSwipes(  
        user_id = me.id,
        target_id = swipe.target_id,
        action = swipe.action
        )

        db.add(new_swipe)
        db.commit()  
    
    if swipe.action in ["like", "super_like"]:
        # Look in UserSwipes to see if THEY liked US
        reverse_swipe = db.query(models.UserSwipes).filter(
            models.UserSwipes.user_id == swipe.target_id, # Them
            models.UserSwipes.target_id == me.id,         # Us
            or_(  
                models.UserSwipes.action == "like",
                models.UserSwipes.action == "super_like"
            )
        ).first()

        if reverse_swipe:
            # Check if match already exists (to prevent duplicates)
            existing_match = db.query(models.Matches).filter(
                or_(
                    and_(
                        models.Matches.user_a_id == me.id,
                        models.Matches.user_b_id == swipe.target_id,
                    ),
                    and_(
                        models.Matches.user_a_id == swipe.target_id,
                        models.Matches.user_b_id == me.id,
                    )
                ),
            ).first()

            if not existing_match:
                # Create the Match
                new_match = models.Matches(user_a_id=me.id, user_b_id=swipe.target_id)
                db.add(new_match)
                db.commit()
                is_match = True
                match_id = new_match.id
            else:
                #re-swiping the same way reaches here with the match already
                #made; the client still needs its id to open the match page
                match_id = existing_match.id

        #NOTHING IS PUSHED FROM HERE, for either outcome.
        #
        #A MATCH IS NOT ANNOUNCED YET. The person being liked only hears about
        #it once the one who completed the match has confirmed on the match
        #page (POST /matches/{id}/confirm) - until then get_matches does not
        #even show it to them, so there is nothing to tell them about. Backing
        #out of that page leaves the match on hold, and on hold means silent:
        #they are told when somebody decides, not when somebody matches.
        #
        #AND A LIKE IS NOT ANNOUNCED AT ALL. "someone liked you" would point
        #at a deck where they cannot be found - see notifications.py for why
        #that push would be worse than nothing.

    #THE SWIPER IS NOT NOTIFIED ABOUT THEIR OWN MATCH. The matches page is
    #the entrance to every live match, whatever happened to the swipe or the
    #app, so a stored row would have nothing to rescue - and it would make
    #'match' mean two different things (see the notify dedupe), give the
    #wrong title to whoever completed the match, and sit dead in the bell
    #once they had answered.

    #match_id so the client can confirm or decline the match it just created.
    #
    #IT IS SET WHETHER OR NOT THIS SWIPE CREATED THE MATCH, while `data` is
    #true only the first time. A retried swipe finds the match already there,
    #so the client has to key off match_id - `data` alone makes a successful
    #retry look like no match at all.
    return {"data": is_match, "match_id": match_id}
