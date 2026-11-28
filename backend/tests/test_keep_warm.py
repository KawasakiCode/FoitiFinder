"""The self-ping that keeps the free instance from spinning down.

WHY A BACKGROUND TASK GETS TESTS. Its whole failure mode is silence. If it
never starts, or starts and pings the wrong url, or dies on the first refused
connection, nothing says so - the service simply sleeps, and the first
evidence is a user waiting a minute for the feed to load. Nothing else in this
backend fails that quietly, which is the entire argument for pinning it.

THE THREE THINGS THAT CAN GO WRONG, and there is a test class for each:

  * IT RUNS WHEN IT SHOULD AND NOT OTHERWISE. It is gated on
    RENDER_EXTERNAL_URL, which Render sets and a laptop does not, so the gate
    is also what stops the test suite spawning a real ten-minute loop.
  * IT PINGS THE RIGHT URL. localhost would not reset Render's idle timer -
    only inbound traffic does, and a request that never leaves the container
    is not inbound - so pinging the public url is not a detail, it is the
    mechanism. A url built wrong does nothing and says nothing.
  * ONE BAD REQUEST DOES NOT END THE LOOP. Over a month of ten-minute ticks,
    a refused connection during a deploy and a 502 from the router mid-restart
    are both certainties. An exception escaping ping_once would kill the task
    and stop every later ping for the life of the process.

WHAT IS NOT TESTED is the loop's sleeping. asyncio.sleep(600) is asyncio's to
get right, and a test that monkeypatched the interval to zero would only prove
that a while-loop loops. The interval itself is checked as a number instead.
"""

import asyncio
import logging

import httpx
import pytest

import keep_warm
from app_logging import logger


def start_then_stop():
    """What start() returns, with the task immediately cancelled again.

    start() calls asyncio.create_task, which needs a running loop, so it
    cannot simply be called from a plain test. Going through stop() as well is
    deliberate: it means every one of these tests also asserts that shutdown
    works for both a real task and None.
    """
    async def run():
        task = keep_warm.start()
        await keep_warm.stop(task)
        return task

    return asyncio.run(run())


def ping(handler, url="https://svc.onrender.com/health"):
    """One ping_once against a fake transport, and whether it raised."""
    async def run():
        transport = httpx.MockTransport(handler)
        async with httpx.AsyncClient(transport=transport) as client:
            await keep_warm.ping_once(client, url)

    asyncio.run(run())


@pytest.fixture(autouse=True)
def no_inherited_environment(monkeypatch):
    #THE TESTS MUST NOT SEE THE DEVELOPER'S SHELL. Any of these three being
    #set in the environment that ran pytest would otherwise change the answers
    #and make the suite pass or fail depending on whose machine it is.
    for name in ("RENDER", "RENDER_EXTERNAL_URL", "KEEP_WARM_URL", "KEEP_WARM"):
        monkeypatch.delenv(name, raising=False)


class TestWhetherItRunsAtAll:
    def test_it_stays_asleep_off_render(self):
        #A LAPTOP AND CI MUST NOT PING ANYTHING. There is no public url to
        #ping, and a background task firing during a test run would be a
        #surprise outbound request from the test suite.
        assert start_then_stop() is None

    def test_it_runs_when_render_supplies_a_url(self, monkeypatch):
        monkeypatch.setenv("RENDER_EXTERNAL_URL", "https://svc.onrender.com")
        assert start_then_stop() is not None

    def test_keep_warm_off_beats_a_perfectly_good_url(self, monkeypatch):
        #THE SWITCH TO USE ON A PAID INSTANCE, where there is no spin-down to
        #prevent and the pings are waste. It has to work from the dashboard
        #without a code change, so it is checked before the url is.
        monkeypatch.setenv("RENDER_EXTERNAL_URL", "https://svc.onrender.com")
        monkeypatch.setenv("KEEP_WARM", "off")
        assert start_then_stop() is None

    @pytest.mark.parametrize("value", ["off", "0", "false", "no", "OFF", " Off "])
    def test_the_ways_of_saying_no(self, monkeypatch, value):
        #CASE AND WHITESPACE ARE WHAT A DASHBOARD FIELD PRODUCES, and somebody
        #typing "Off" meant off. Silently ignoring it would leave the pings
        #running while the dashboard says they are not.
        monkeypatch.setenv("KEEP_WARM", value)
        assert keep_warm.is_disabled()

    @pytest.mark.parametrize("value", ["on", "1", "true", "yes", ""])
    def test_anything_else_means_on(self, monkeypatch, value):
        #INCLUDING THE EMPTY STRING, which is what a deleted dashboard entry
        #can leave behind. The default must be the behaviour that was asked
        #for.
        monkeypatch.setenv("KEEP_WARM", value)
        assert not keep_warm.is_disabled()

    def test_unset_means_on(self):
        assert not keep_warm.is_disabled()

    def test_the_interval_fits_inside_the_spin_down_window(self):
        #Render spins down after fifteen minutes idle. An interval at or above
        #that is not a keep-alive at all, and one just under it leaves no
        #slack for a tick that runs late, so ten minutes is the ceiling here.
        assert keep_warm.INTERVAL_SECONDS <= 10 * 60


class TestWhichUrlItPings:
    def test_it_asks_render_where_it_lives(self, monkeypatch):
        monkeypatch.setenv("RENDER_EXTERNAL_URL", "https://svc.onrender.com")
        assert keep_warm.target_url() == "https://svc.onrender.com/health"

    def test_a_trailing_slash_does_not_become_a_double_one(self, monkeypatch):
        #"https://x/" + "/health" is "https://x//health", which Render answers
        #with a 404 - a ping that resets the idle timer anyway, and so would
        #keep working while being quietly wrong.
        monkeypatch.setenv("RENDER_EXTERNAL_URL", "https://svc.onrender.com/")
        assert keep_warm.target_url() == "https://svc.onrender.com/health"

    def test_an_explicit_url_wins(self, monkeypatch):
        monkeypatch.setenv("RENDER_EXTERNAL_URL", "https://wrong.onrender.com")
        monkeypatch.setenv("KEEP_WARM_URL", "https://right.example")
        assert keep_warm.target_url() == "https://right.example/health"

    def test_an_empty_render_variable_is_not_a_url(self, monkeypatch):
        #THE REASON KEEP_WARM_URL EXISTS. RENDER_EXTERNAL_URL is reported to
        #come through empty on some free web services. Treating "" as an
        #address would ping nothing forever; falling through to None at least
        #gets the warning in start() logged.
        monkeypatch.setenv("RENDER_EXTERNAL_URL", "")
        assert keep_warm.target_url() is None

    def test_whitespace_is_not_a_url_either(self, monkeypatch):
        monkeypatch.setenv("RENDER_EXTERNAL_URL", "   ")
        assert keep_warm.target_url() is None

    def test_an_empty_override_falls_through(self, monkeypatch):
        #a cleared KEEP_WARM_URL must not mask a working RENDER_EXTERNAL_URL
        monkeypatch.setenv("KEEP_WARM_URL", "")
        monkeypatch.setenv("RENDER_EXTERNAL_URL", "https://svc.onrender.com")
        assert keep_warm.target_url() == "https://svc.onrender.com/health"

    def test_nothing_anywhere_is_none(self):
        assert keep_warm.target_url() is None


class TestOnePing:
    def test_it_requests_exactly_the_url_it_was_given(self):
        seen = []

        def handler(request):
            seen.append(str(request.url))
            return httpx.Response(200, json={"status": "ok"})

        ping(handler, "https://svc.onrender.com/health")
        assert seen == ["https://svc.onrender.com/health"]

    def test_a_healthy_answer_says_nothing(self, caplog):
        #4,320 OF THESE A MONTH. A line per success would bury every log entry
        #that matters, which is also why the inbound half of each ping is
        #filtered out of uvicorn's access log.
        #
        #THE SENTINEL IS NOT DECORATION. "nothing was logged" also holds when
        #the logger cannot log at all, and that is exactly what happened here:
        #alembic's fileConfig disables every logger it does not name and
        #replaces the root handlers, and conftest runs the real migrations, so
        #this file's assertions were all meaningless until alembic/env.py was
        #given disable_existing_loggers=False. Logging a line of its own first
        #and checking THAT arrives is what makes the silence below evidence.
        with caplog.at_level(logging.INFO, logger="foitifinder"):
            logger.warning("sentinel: this log is being captured")
            ping(lambda request: httpx.Response(200, json={"status": "ok"}))

        assert "sentinel" in caplog.text
        assert "keep-warm" not in caplog.text

    def test_a_bad_status_is_reported(self, caplog):
        #THE PING STILL WORKED - any inbound request resets the idle timer -
        #so a service answering 503 every ten minutes would stay awake and
        #broken. This line is the only thing that would say so.
        with caplog.at_level(logging.WARNING, logger="foitifinder"):
            ping(lambda request: httpx.Response(503))

        assert "503" in caplog.text
        assert "svc.onrender.com" in caplog.text

    def test_a_refused_connection_does_not_escape(self, caplog):
        #THE MOST IMPORTANT TEST IN THE FILE. This happens on every deploy. If
        #the exception escaped, the task would die and the pings would stop
        #for the life of the process - the service would spin down and the log
        #would carry one stack trace from a week earlier to explain it.
        def handler(request):
            raise httpx.ConnectError("connection refused")

        with caplog.at_level(logging.WARNING, logger="foitifinder"):
            ping(handler)

        assert "failed" in caplog.text
        assert "ConnectError" in caplog.text

    def test_a_timeout_does_not_escape_either(self, caplog):
        def handler(request):
            raise httpx.ReadTimeout("too slow")

        with caplog.at_level(logging.WARNING, logger="foitifinder"):
            ping(handler)

        assert "ReadTimeout" in caplog.text

    def test_the_log_line_names_the_class_not_the_message(self, caplog):
        #the message can be long and repeats the url that is already on the
        #line; the class is what distinguishes the cases worth telling apart
        def handler(request):
            raise httpx.ConnectError("a very long explanation nobody needs")

        with caplog.at_level(logging.WARNING, logger="foitifinder"):
            ping(handler)

        assert "a very long explanation" not in caplog.text
