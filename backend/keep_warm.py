"""Keeping the free instance awake, from inside the process.

WHAT THIS REPLACES. A GitHub Actions workflow curled /health every ten
minutes. This does the same from the running process: no third-party
scheduler, nothing outside the repository to configure, and no account
somebody has to still own in a year.

IT WORKS, AND THE REASON IS WORTH BEING EXACT ABOUT, because the obvious
objection is that a service cannot keep itself awake. Render spins a free web
service down after fifteen minutes with no INBOUND traffic. A request to
localhost is not inbound - it never leaves the container, and it would do
nothing at all. A request to the service's own PUBLIC url is: it goes out
through Render's egress, out to the internet, and back in through Render's
router, arriving as ordinary inbound traffic. So the url is the whole trick,
and pinging the wrong one fails silently by doing nothing.

WHAT IT CANNOT DO IS RECOVER, and that is an accepted trade rather than an
oversight. There is no process while the service is down, so there is nothing
to send the ping: a crash, an OOM kill inside 512MB, or a failed deploy leaves
it asleep until a real request arrives, and that request pays the ~60s cold
start against the app's 30s timeout - so it fails rather than merely feels
slow. An external scheduler could have woken it; this cannot. What makes it
tolerable is that the app reports its own failures (sentry_flutter), so the
cold start surfaces as a client-side error and somebody can spin it back up.

THE COST IS THE SAME EITHER WAY. Keeping one service awake spends 744 of the
workspace's 750 free instance hours in a 31-day month, so there is room for
exactly ONE always-awake free service. A second would exhaust the cap around
mid-month, and Render then suspends every free web service in the workspace,
not only the one that overspent.

RENDER'S POLICY NAMES THIS SHAPE OF TRAFFIC: "Render may suspend a Free web
service that initiates an uncommonly high volume of traffic over the public
internet." Ten minutes is 4,320 requests a month, which no ordinary reading
calls high volume, but the clause exists and this is traffic the service
itself initiates - unlike an external cron, whose requests are only inbound.
KEEP_WARM=off stops it from the dashboard without a deploy, which is also the
switch to use the day this moves to a paid instance and there is no spin-down
left to prevent.
"""

import asyncio
import os

import httpx

from app_logging import logger

#TEN MINUTES, NOT FIVE. The window is fifteen, so ten already carries five
#minutes of slack for a tick that runs late. Five would double the requests
#without protecting anything that the first ten minutes does not already
#cover.
INTERVAL_SECONDS = 600

#MORE GENEROUS THAN THE APP'S OWN 30s TIMEOUT. If the service is awake this
#answers in milliseconds, so the only thing a long timeout changes is how
#patient the loop is when something is genuinely wrong - and a false alarm
#every ten minutes would be worse than a slow one.
_TIMEOUT_SECONDS = 30.0

_OFF_VALUES = {"0", "off", "false", "no"}


def is_disabled() -> bool:
    """Whether KEEP_WARM says not to.

    AN OFF SWITCH THAT NEEDS NO DEPLOY, because the one certain thing about
    this module is that it goes wrong the day the service moves to a paid
    instance: there is no spin-down to prevent then, and the pings become pure
    waste. UNSET MEANS ON - the default has to be the behaviour that was asked
    for, not one that depends on remembering to set a variable.
    """
    return os.getenv("KEEP_WARM", "").strip().lower() in _OFF_VALUES


def target_url() -> str | None:
    """The absolute url to ping, or None when there is nothing worth pinging.

    RENDER_EXTERNAL_URL IS THE GATE AS WELL AS THE ADDRESS. Render sets it on
    a web service and nothing else does, so a laptop and a CI runner have no
    such variable and neither starts pinging - which is why there is no
    separate "am I in production" flag here to get wrong, and why the test
    suite never spawns this task by accident.

    KEEP_WARM_URL OVERRIDES IT because of a report that the variable can come
    through empty on a free web service. Unconfirmed, but the failure it would
    cause is silence, and silence is the one failure this module must not
    have - see start(), which logs which of the two it found.
    """
    for base in (os.getenv("KEEP_WARM_URL"), os.getenv("RENDER_EXTERNAL_URL")):
        if base and base.strip():
            return base.strip().rstrip("/") + "/health"
    return None


async def ping_once(client: httpx.AsyncClient, url: str) -> None:
    """One request, and never an exception.

    THE LOOP HAS TO SURVIVE EVERY OUTCOME. A refused connection during a
    deploy, a DNS hiccup, a 502 from the router mid-restart: over a month of
    ten-minute ticks all of those are normal, and an exception escaping here
    would kill the task and stop the pings for the whole life of the process,
    with nothing in the log to say it had happened.

    SUCCESS IS SILENT. 4,320 lines a month would bury everything else, and the
    inbound half of each ping is already filtered out of uvicorn's access log
    (app_logging._QuietHealthChecks). Only trouble earns a line.
    """
    try:
        response = await client.get(url)
    except Exception as exc:
        #THE EXCEPTION CLASS, NOT ITS MESSAGE. The class is what distinguishes
        #the cases worth telling apart - ConnectError from ReadTimeout - while
        #the message is long, repeats the url already on this line, and can
        #carry request detail nobody wants in a log that anybody with
        #dashboard access can read.
        logger.warning("keep-warm: %s failed (%s)", url, type(exc).__name__)
        return

    if response.status_code != 200:
        #WORTH SEEING EVEN THOUGH THE PING DID ITS JOB. The idle timer resets
        #on any inbound request, so a service answering 500 every ten minutes
        #stays awake and broken, and this is the only line that would say so.
        #Render also answers some paths itself while a service is spun down,
        #so a non-200 can equally mean the url points somewhere this app is
        #not.
        logger.warning("keep-warm: %s answered %s", url, response.status_code)


async def _ping_forever(url: str) -> None:
    #SLEEPS FIRST, PINGS SECOND. The service has just taken inbound traffic -
    #the deploy's own health check - so the idle timer is already fresh, and a
    #request sent before uvicorn has finished binding would log a failure that
    #means nothing.
    #
    #ONE CLIENT FOR THE PROCESS LIFETIME, so the connection and its TLS
    #handshake are paid for once rather than every ten minutes.
    async with httpx.AsyncClient(timeout=_TIMEOUT_SECONDS) as client:
        while True:
            await asyncio.sleep(INTERVAL_SECONDS)
            await ping_once(client, url)


def start() -> asyncio.Task | None:
    """Begin pinging, or say in the log why nothing is going to happen.

    EVERY PATH OUT OF HERE IS LOGGED, which is the point. A keep-alive that
    silently does nothing is indistinguishable from one that works - the
    service simply sleeps - and the first evidence would be somebody waiting a
    minute for the feed to load. One line at boot makes it checkable instead.
    """
    if is_disabled():
        logger.info("keep-warm: off (KEEP_WARM)")
        return None

    url = target_url()
    if not url:
        if os.getenv("RENDER"):
            #ON RENDER THIS IS A REAL PROBLEM, and it is the unconfirmed
            #empty-variable case, so it names the fix and not the symptom.
            logger.warning(
                "keep-warm: no RENDER_EXTERNAL_URL, so this service will spin "
                "down after 15 minutes idle and the next request will wait "
                "~60s for it. Set KEEP_WARM_URL to the service's public url."
            )
        else:
            #ANYWHERE ELSE IT IS THE NORMAL STATE - a laptop and CI have no
            #such variable - so it is not worth a warning on every console.
            logger.info("keep-warm: not running (no RENDER_EXTERNAL_URL)")
        return None

    logger.info("keep-warm: %s every %d minutes", url, INTERVAL_SECONDS // 60)
    return asyncio.create_task(_ping_forever(url))


async def stop(task: asyncio.Task | None) -> None:
    """Cancel the loop and wait for it to actually be finished.

    AWAITED RATHER THAN FIRED AND FORGOTTEN: without this the interpreter can
    reach exit with the task still pending, which asyncio reports as "Task was
    destroyed but it is pending!" on every shutdown - noise that teaches
    people to ignore shutdown warnings, which are occasionally real.
    """
    if task is None:
        return

    task.cancel()
    try:
        await task
    except asyncio.CancelledError:
        #EXPECTED: the cancel() above is what raised it.
        pass
