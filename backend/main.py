"""The app itself: everything else lives next door.

WHAT USED TO BE HERE. One 1,300-line file with twenty-one endpoints, the
pydantic models they answer with, the auth dependencies, the notification
helper and the Firebase setup. Nothing was wrong with any of it except that
nobody can hold it in their head, and the three functions that decide who is
calling were buried in the middle of it.

  auth.py            who is calling, and nothing else
  firebase_app.py    the Admin SDK, initialised once
  app_logging.py     the logger everything shares
  api_models.py      the shapes endpoints answer with
  notifications.py   sending a push AND recording the row
  routers/           the endpoints, grouped by what they are about

THE INCLUDE ORDER BELOW IS LOAD-BEARING. FastAPI matches routes in the order
they were registered, so /users/me and /users/feed must be registered BEFORE
/users/{user_id}/profile - otherwise "me" is read as a user_id and every
request for your own row becomes a lookup for a user called "me".
"""

import logging  # noqa: F401  (kept so `uvicorn main:app --log-level` is unsurprising)
import os
from contextlib import asynccontextmanager

from dotenv import load_dotenv
from fastapi import FastAPI, Request, status
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

import app_version
import error_reporting
import keep_warm
from app_logging import logger
from routers import (
    feed,
    matches,
    notifications,
    photos,
    profiles,
    reports,
    swipes,
    users,
)

load_dotenv()

#BEFORE FastAPI(), not after. The integration wraps the ASGI app, so a Sentry
#started once the routers are included sees less than you would expect - and
#an exception thrown while the app is being built is exactly the kind that
#takes the whole deploy down silently.
#
#Does nothing without SENTRY_DSN, which is the normal state for tests and CI.
#See error_reporting for what it refuses to send.
error_reporting.install()

#THE INTERACTIVE DOCS ARE OFF UNLESS SOMEBODY ASKS FOR THEM.
#
#FastAPI() serves /docs, /redoc and /openapi.json to anybody, with no auth, and
#they describe every endpoint, every field name and every shape this API
#accepts. That is not a vulnerability by itself - nothing there is secret, and
#an attacker can find endpoints by trying - but it is the difference between
#reading the map and drawing it, and this API answers questions about students'
#religion and sexual orientation.
#
#AN ENV VAR AND NOT kDebugMode's EQUIVALENT, because "is this production" is
#not a thing the process knows: the same image runs on Render and on a laptop,
#and guessing from DATABASE_URL or a missing .env would be a rule that breaks
#the first time somebody points a local run at a real database. Set
#API_DOCS=on in the shell to get them back; Render simply never sets it.
_docs_enabled = os.getenv("API_DOCS", "").lower() in {"1", "on", "true", "yes"}

#THE BACKGROUND PING LIVES AND DIES WITH THE APP.
#
#A LIFESPAN RATHER THAN @app.on_event("startup"), which FastAPI deprecated,
#and rather than a task started at import time: importing this module must
#stay free of side effects, because the test suite imports it with no event
#loop running and asyncio.create_task would raise on the spot.
#
#THE SHUTDOWN HALF EARNS ITS KEEP AS MUCH AS THE STARTUP HALF. Render restarts
#this process on every deploy, and a task still pending at exit makes asyncio
#print "Task was destroyed but it is pending!" every single time - noise that
#trains people to ignore shutdown warnings.
@asynccontextmanager
async def lifespan(app: FastAPI):
    ping = keep_warm.start()
    try:
        yield
    finally:
        await keep_warm.stop(ping)


app = FastAPI(
    lifespan=lifespan,
    docs_url="/docs" if _docs_enabled else None,
    redoc_url="/redoc" if _docs_enabled else None,
    openapi_url="/openapi.json" if _docs_enabled else None,
)

if _docs_enabled:
    #LOUD, because the one way this goes wrong is somebody setting it on the
    #Render dashboard to debug something at two in the morning and leaving it
    logger.warning("API_DOCS is on: /docs and /openapi.json are being served")


#SAYS WHICH DATABASE on every start, because the answer is invisible otherwise
#and getting it wrong is silent: DATABASE_URL set in a shell beats
#backend/.env, so a uvicorn started in the same window as an `alembic upgrade`
#against Neon will happily serve PRODUCTION data on localhost:8000.
#
#Host and database name only - never the password, because this line ends up
#in every log and every screenshot of one.
from database.database import SQLALCHEMY_DATABASE_URL  # noqa: E402

logger.info(
    "database: %s",
    SQLALCHEMY_DATABASE_URL.split("@")[-1] if SQLALCHEMY_DATABASE_URL else "NOT SET",
)

#A REJECTED REQUEST IS A BROKEN CLIENT, AND SILENCE IS THE WORST OUTCOME.
#
#FastAPI answers a malformed body with 422 before any endpoint runs, so there
#is nowhere in the handlers to notice it. Nobody is doing this by hand - it
#means a build is sending something the server does not accept, and the user
#sees a swipe that never registers (the retry queue correctly refuses to
#retry a 422, since the answer would not change). Logged with the path and the
#reason so it shows up in the server log instead of only on one phone.
@app.exception_handler(RequestValidationError)
async def log_rejected_request(request: Request, exc: RequestValidationError):
    logger.warning("422 %s %s: %s", request.method, request.url.path, exc.errors())
    return JSONResponse(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                        content={"detail": jsonable_encoder(exc.errors())})


#the endpoints. users/feed/photos first, so their literal paths win over
#/users/{user_id} - see the note at the top of this file.
app.include_router(users.router, tags=["users"])
app.include_router(feed.router, tags=["feed"])
app.include_router(photos.router, tags=["photos"])
app.include_router(swipes.router, tags=["swipes"])
app.include_router(matches.router, tags=["matches"])
app.include_router(notifications.router, tags=["notifications"])
app.include_router(reports.router, tags=["reports"])
#LAST, because /users/{user_id}/profile would otherwise swallow /users/me
app.include_router(profiles.router, tags=["profiles"])

#RENDER'S HEALTH CHECK PATH, set in the service's settings - so this is
#polled every few seconds, forever, by the platform itself. It decides
#whether a deploy goes live and whether the running service is considered
#alive. The access log lines it produces are filtered out in
#app_logging.py; a non-200 from here still gets logged.
#
#ALSO THE KEEP-ALIVE TARGET, and something does hit it: keep_warm.py asks
#for this path every ten minutes from inside this very process, so Render
#never reaches its 15-minute spin-down and nobody pays the ~60s cold start.
#
#RENDER'S OWN HEALTH-CHECK POLLING DOES NOT PREVENT THAT SPIN-DOWN. Only
#INBOUND traffic resets the idle timer and the platform's own probes do not
#count. A request to localhost would not count either - it never leaves the
#container. A request to the service's own PUBLIC url does: it goes out
#through Render's egress and comes back in through the public router, which is
#exactly what keep_warm.py sends. That distinction IS the mechanism.
#
#See that module's header for the rest: the cost (744 of the workspace's 750
#free instance hours in a 31-day month, so there is room for exactly one
#always-awake free service) and the thing it cannot do (wake a service that is
#already down, because there is no process left to send the ping).
#
#IT MUST NOT TOUCH THE DATABASE. No Depends(get_db), no query, nothing. Neon's
#free plan allows ~400 compute hours a month and suspends after 5 minutes of
#inactivity, so a ping that opens a connection would keep the compute awake
#half of every hour - roughly 365 hours a month, almost the entire allowance
#burnt on pings before a single real user. Over the limit Neon suspends the
#project until the next billing period.
#
#So: Render stays warm, Neon sleeps normally and wakes only for real traffic
#(transparently - see pool_pre_ping in database/database.py).
#
#DO NOT ADD A DATABASE CHECK HERE, however tempting. It would make this a
#readiness check rather than a liveness one, which sounds better and costs
#the entire Neon allowance: the platform polls this constantly, and every
#poll would hold the compute awake.
@app.get("/health")
def health():
    return {"status": "ok"}


#THE OLDEST BUILD THIS API WILL STILL TALK TO - see app_version.py for what
#the number is for and when it is raised.
#
#NO AUTHENTICATION, deliberately. A build old enough to be refused may also be
#old enough to get signing in wrong, and an update wall that only appears once
#you have logged in is a wall with a door next to it. It discloses nothing: the
#answer is the same integer for everybody and is already inside every APK.
#
#NO DATABASE EITHER, for the same reason /health does not touch it: this is
#called on every launch, and a constant does not need Neon awake to be read.
@app.get("/app/minimum-build")
def minimum_build():
    return app_version.MINIMUM_BUILD
