from __future__ import annotations

import json
import os
import runpy
import tempfile
import threading
import tomllib
import unittest
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
from decimal import Decimal
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlsplit
from urllib.request import Request, urlopen
from unittest.mock import patch

import server


EXPECTED_INDICATORS = (
    ("KOSPI", "코스피", "2812.45"),
    ("KOSDAQ", "코스닥", "845.32"),
)
GLOBAL_TICKERS = ("VIXY", "QQQ", "ONEQ", "SPY", "SOXQ", "IBIT", "GLD")
GLOBAL_PRICES = {
    ticker: str(Decimal("30") + Decimal(index) * Decimal("10.25"))
    for index, ticker in enumerate(GLOBAL_TICKERS)
}
EXPECTED_COLD_API_REQUESTS = 21


def complete_indicator_rows() -> list[dict[str, object]]:
    return [
        {
            "symbol": symbol,
            "timestamp": "2026-09-01T15:30:00+09:00",
            "lastPrice": last_price,
        }
        for symbol, _name, last_price in EXPECTED_INDICATORS
    ]


def benchmark_candles(symbol: str) -> list[dict[str, object]]:
    base = Decimal(2780 if symbol == "KOSPI" else 820)
    current = Decimal("2812.45" if symbol == "KOSPI" else "845.32")
    start = datetime(2026, 8, 11, 9, 0, tzinfo=server.SEOUL)
    rows = []
    for index in range(22):
        close = current if index == 21 else base + index
        open_price = close - 1
        high_price = close + 2
        low_price = close - 2
        rows.append(
            {
                "timestamp": (start + timedelta(days=index)).isoformat(),
                "openPrice": str(open_price),
                "highPrice": str(high_price),
                "lowPrice": str(low_price),
                "closePrice": str(close),
                "volume": str(500_000_000 + index),
            }
        )
    return list(reversed(rows))


def global_candles(symbol: str) -> list[dict[str, object]]:
    current = Decimal(GLOBAL_PRICES[symbol])
    base = current - Decimal("2.5")
    start = datetime(2026, 8, 13, 9, 30, tzinfo=server.SEOUL)
    rows = []
    for index in range(20):
        close = current if index == 19 else base + Decimal(index) / Decimal(10)
        rows.append(
            {
                "timestamp": (start + timedelta(days=index)).isoformat(),
                "openPrice": str(close - Decimal("0.2")),
                "highPrice": str(close + Decimal("0.4")),
                "lowPrice": str(close - Decimal("0.4")),
                "closePrice": str(close),
                "volume": str(1_000_000 + index),
            }
        )
    return list(reversed(rows))


def investor_flow_record() -> dict[str, object]:
    return {
        "date": "2026-09-01",
        "updatedAt": "2026-09-01T15:31:00+09:00",
        "individual": {
            "buyAmount": "5200000000000",
            "sellAmount": "5350000000000",
        },
        "foreigner": {
            "buyAmount": "2700000000000",
            "sellAmount": "2550000000000",
        },
        "institution": {
            "buyAmount": "2100000000000",
            "sellAmount": "2180000000000",
            "breakdown": {},
        },
        "otherCorporation": {
            "buyAmount": "100000000000",
            "sellAmount": "50000000000",
        },
    }


RANKING_SYMBOLS = {
    "MARKET_TRADING_AMOUNT": ["005930", "000660", "035420", "005380", "068270"],
    "TOP_GAINERS": ["247540", "086520", "196170"],
    "TOP_LOSERS": ["035720", "051910", "207940"],
}

STOCK_NAMES = {
    "005930": "삼성전자",
    "000660": "SK하이닉스",
    "035420": "NAVER",
    "005380": "현대차",
    "068270": "셀트리온",
    "247540": "에코프로비엠",
    "086520": "에코프로",
    "196170": "알테오젠",
    "035720": "카카오",
    "051910": "LG화학",
    "207940": "삼성바이오로직스",
}


def ranking_payload(ranking_type: str) -> dict[str, object]:
    symbols = RANKING_SYMBOLS[ranking_type]
    return {
        "result": {
            "rankedAt": "2026-09-01T15:30:00+09:00",
            "rankings": [
                {
                    "rank": index,
                    "symbol": symbol,
                    "currency": "KRW",
                    "price": {
                        "lastPrice": str(70_000 + index * 100),
                        "basePrice": "70000",
                        "changeRate": str(Decimal(index) / Decimal(100)),
                    },
                    "tradingVolume": str(1_000_000 - index),
                    "tradingAmount": str(100_000_000_000 - index),
                }
                for index, symbol in enumerate(symbols, start=1)
            ],
        }
    }


def call_wsgi(
    app: server.MumchitWSGIApplication,
    path: str,
    *,
    method: str = "GET",
    query: str = "",
    remote_addr: str = "198.51.100.10",
    headers: dict[str, str] | None = None,
) -> tuple[int, dict[str, str], dict[str, object]]:
    captured: dict[str, object] = {}

    def start_response(status: str, response_headers: list[tuple[str, str]]) -> None:
        captured["status"] = status
        captured["headers"] = dict(response_headers)

    environ: dict[str, object] = {
        "REQUEST_METHOD": method,
        "PATH_INFO": path,
        "QUERY_STRING": query,
        "REMOTE_ADDR": remote_addr,
    }
    for name, value in (headers or {}).items():
        environ["HTTP_" + name.upper().replace("-", "_")] = value

    body = b"".join(app(environ, start_response))
    status_code = int(str(captured["status"]).split(" ", 1)[0])
    response_headers = captured["headers"]
    assert isinstance(response_headers, dict)
    return status_code, response_headers, json.loads(body)


class FakeTossHandler(BaseHTTPRequestHandler):
    token_calls = 0
    token_failure_status: int | None = None
    token_failure_payload: dict[str, object] | None = None
    api_requests: list[tuple[str, dict[str, str]]] = []
    valid_token = ""
    reject_indicator_once = False
    indicator_rejected = False
    indicator_rows: list[dict[str, object]] | None = None
    calendar_redirect_location: str | None = None
    optional_failures: set[str] = set()
    response_overrides: dict[str, dict[str, object]] = {}

    def log_message(self, _format: str, *args: object) -> None:
        return

    def _send(self, status: int, payload: dict[str, object]) -> None:
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self) -> None:
        if self.path != "/oauth2/token":
            self._send(404, {"error": "not_found"})
            return

        length = int(self.headers.get("Content-Length", "0"))
        form = parse_qs(self.rfile.read(length).decode("utf-8"))
        if (
            form.get("grant_type") != ["client_credentials"]
            or form.get("client_id") != ["test-client"]
            or form.get("client_secret") != ["test-secret"]
        ):
            self._send(401, {"error": "invalid_client"})
            return

        type(self).token_calls += 1
        if type(self).token_failure_status is not None:
            self._send(
                type(self).token_failure_status,
                type(self).token_failure_payload
                or {"error": "test-token-failure"},
            )
            return
        type(self).valid_token = f"test-token-{type(self).token_calls}"
        self._send(
            200,
            {
                "access_token": type(self).valid_token,
                "token_type": "Bearer",
                "expires_in": 3600,
            },
        )

    def do_GET(self) -> None:
        parsed = urlsplit(self.path)
        query = parse_qs(parsed.query)
        headers = {key: value for key, value in self.headers.items()}
        type(self).api_requests.append((self.path, headers))

        if self.headers.get("Authorization") != f"Bearer {type(self).valid_token}":
            self._send(
                401,
                {"error": {"code": "invalid-token", "message": "invalid"}},
            )
            return

        request_key: str | None = None
        if parsed.path.endswith("/candles") and "/market-indicators/" in parsed.path:
            request_key = f"benchmark:{parsed.path.split('/')[-2]}"
        elif parsed.path == "/api/v1/candles":
            request_key = f"global-chart:{query.get('symbol', [''])[0]}"
        elif parsed.path == "/api/v1/prices":
            request_key = "global-prices"
        elif parsed.path.endswith("/investor-trading") and "/market-indicators/" in parsed.path:
            request_key = f"investor-flow:{parsed.path.split('/')[-2]}"
        elif parsed.path == "/api/v1/exchange-rate":
            request_key = "exchange-rate"
        elif parsed.path == "/api/v1/rankings":
            request_key = f"ranking:{query.get('type', [''])[0]}"
        elif parsed.path == "/api/v1/stocks":
            request_key = "stock-names"

        if request_key in type(self).optional_failures:
            self._send(
                500,
                {"error": {"code": "optional-test-failure", "message": "failed"}},
            )
            return
        if request_key in type(self).response_overrides:
            self._send(200, type(self).response_overrides[request_key])
            return

        if parsed.path == "/api/v1/market-calendar/US":
            now = datetime.now(server.SEOUL)
            self._send(200, {"result": {"today": {
                "date": now.date().isoformat(),
                "regularMarket": {"startTime": (now - timedelta(hours=1)).isoformat(),
                                  "endTime": (now + timedelta(hours=1)).isoformat()}
            }}})
            return
        if parsed.path == "/api/v1/market-indicators/prices" and "KR_BOND_3Y" in query.get("symbols", [""])[0]:
            self._send(200, {"result": [
                {"symbol": symbol, "lastPrice": value, "timestamp": "2026-09-01T15:30:00+09:00"}
                for symbol, value in (("KR_BOND_3Y", "2.80"), ("KR_BOND_10Y", "3.15"))
            ]})
            return
        if parsed.path == "/api/v1/market-indicators/prices":
            if type(self).reject_indicator_once and not type(self).indicator_rejected:
                type(self).indicator_rejected = True
                self._send(
                    401,
                    {"error": {"code": "expired-token", "message": "expired"}},
                )
                return
            rows = type(self).indicator_rows
            if rows is None:
                rows = complete_indicator_rows()
            self._send(200, {"result": rows})
            return

        if parsed.path == "/api/v1/prices":
            requested = query.get("symbols", [""])[0].split(",")
            self._send(
                200,
                {
                    "result": [
                        {
                            "symbol": ticker,
                            "timestamp": "2026-09-01T15:30:00-04:00",
                            "lastPrice": GLOBAL_PRICES[ticker],
                            "currency": "USD",
                        }
                        for ticker in requested
                        if ticker in GLOBAL_PRICES
                    ]
                },
            )
            return

        if parsed.path == "/api/v1/market-calendar/KR":
            if type(self).calendar_redirect_location:
                self.send_response(302)
                self.send_header("Location", type(self).calendar_redirect_location)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            now = datetime.now(server.SEOUL)
            start = (now - timedelta(hours=1)).isoformat(timespec="seconds")
            end = (now + timedelta(hours=1)).isoformat(timespec="seconds")
            tomorrow = now + timedelta(days=1)
            next_start = tomorrow.replace(hour=9, minute=0, second=0, microsecond=0).isoformat()
            next_end = tomorrow.replace(hour=15, minute=30, second=0, microsecond=0).isoformat()
            self._send(
                200,
                {
                    "result": {
                        "today": {
                            "date": now.date().isoformat(),
                            "integrated": {
                                "preMarket": None,
                                "regularMarket": {"startTime": start, "endTime": end},
                                "afterMarket": None,
                            },
                        },
                        "previousBusinessDay": {
                            "date": (now - timedelta(days=1)).date().isoformat(),
                            "integrated": None,
                        },
                        "nextBusinessDay": {
                            "date": tomorrow.date().isoformat(),
                            "integrated": {
                                "preMarket": None,
                                "regularMarket": {
                                    "startTime": next_start,
                                    "endTime": next_end,
                                },
                                "afterMarket": None,
                            },
                        },
                    }
                },
            )
            return

        if request_key and request_key.startswith("benchmark:"):
            symbol = request_key.split(":", 1)[1]
            self._send(200, {"result": {"candles": benchmark_candles(symbol), "nextBefore": None}})
            return

        if request_key and request_key.startswith("global-chart:"):
            symbol = request_key.split(":", 1)[1]
            self._send(
                200,
                {"result": {"candles": global_candles(symbol), "nextBefore": None}},
            )
            return

        if request_key and request_key.startswith("investor-flow:"):
            self._send(
                200,
                {"result": {"records": [investor_flow_record()], "nextUntil": None}},
            )
            return

        if request_key == "exchange-rate":
            self._send(
                200,
                {
                    "result": {
                        "baseCurrency": "USD",
                        "quoteCurrency": "KRW",
                        "rate": "1380.5",
                        "midRate": "1375",
                        "basisPoint": "40",
                        "rateChangeType": "UP",
                        "validFrom": "2026-09-01T15:30:00+09:00",
                        "validUntil": "2026-09-01T15:31:00+09:00",
                    }
                },
            )
            return

        if request_key and request_key.startswith("ranking:"):
            ranking_type = request_key.split(":", 1)[1]
            self._send(200, ranking_payload(ranking_type))
            return

        if request_key == "stock-names":
            requested = query.get("symbols", [""])[0].split(",")
            self._send(
                200,
                {
                    "result": [
                        {"symbol": symbol, "name": STOCK_NAMES[symbol]}
                        for symbol in requested
                        if symbol in STOCK_NAMES
                    ]
                },
            )
            return

        self._send(404, {"error": {"code": "not-found"}})


class RedirectCaptureHandler(BaseHTTPRequestHandler):
    authorization: str | None = None

    def log_message(self, _format: str, *args: object) -> None:
        return

    def do_GET(self) -> None:
        type(self).authorization = self.headers.get("Authorization")
        body = b'{"result":{}}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class MarketProxyTests(unittest.TestCase):
    def setUp(self) -> None:
        FakeTossHandler.token_calls = 0
        FakeTossHandler.token_failure_status = None
        FakeTossHandler.token_failure_payload = None
        FakeTossHandler.api_requests = []
        FakeTossHandler.valid_token = ""
        FakeTossHandler.reject_indicator_once = False
        FakeTossHandler.indicator_rejected = False
        FakeTossHandler.indicator_rows = None
        FakeTossHandler.calendar_redirect_location = None
        FakeTossHandler.optional_failures = set()
        FakeTossHandler.response_overrides = {}
        RedirectCaptureHandler.authorization = None
        # 웹 시안은 저장소에 없으므로 정적 제공 검사에는 임시 페이지를 쓴다.
        static_root = tempfile.TemporaryDirectory()
        self.addCleanup(static_root.cleanup)
        self.static_directory = Path(static_root.name)
        (self.static_directory / "prototype-v2.html").write_text(
            "멈칫멈칫", encoding="utf-8"
        )
        self._servers: list[ThreadingHTTPServer] = []
        self._threads: list[threading.Thread] = []

        self.upstream = ThreadingHTTPServer(("127.0.0.1", 0), FakeTossHandler)
        self._start(self.upstream)

    def tearDown(self) -> None:
        for http_server in reversed(self._servers):
            http_server.shutdown()
            http_server.server_close()
        for thread in self._threads:
            thread.join(timeout=2)

    def _start(self, http_server: ThreadingHTTPServer) -> None:
        thread = threading.Thread(target=http_server.serve_forever, daemon=True)
        thread.start()
        self._servers.append(http_server)
        self._threads.append(thread)

    def _proxy(
        self,
        *,
        configured: bool = True,
        static_directory: Path | None = None,
        serve_prototype: bool = True,
        market_cache_seconds: float = 5,
    ) -> tuple[ThreadingHTTPServer, str]:
        upstream_port = self.upstream.server_address[1]
        config = server.Config(
            client_id="test-client" if configured else "",
            client_secret="test-secret" if configured else "",
            api_base_url=f"http://127.0.0.1:{upstream_port}",
            host="127.0.0.1",
            port=0,
            market_cache_seconds=market_cache_seconds,
            serve_prototype=serve_prototype,
        )
        proxy = server.create_server(
            config,
            static_directory=static_directory or self.static_directory,
        )
        self._start(proxy)
        return proxy, f"http://127.0.0.1:{proxy.server_address[1]}"

    def _wsgi_app(
        self,
        *,
        requests_per_minute: int = 60,
        burst: int = 10,
        global_requests_per_minute: int = 300,
        global_burst: int = 40,
        client_ip_header: str | None = None,
    ) -> server.MumchitWSGIApplication:
        upstream_port = self.upstream.server_address[1]
        config = server.Config(
            client_id="test-client",
            client_secret="test-secret",
            api_base_url=f"http://127.0.0.1:{upstream_port}",
            host="0.0.0.0",
            port=8080,
            production=True,
            serve_prototype=False,
            require_credentials=True,
            client_requests_per_minute=requests_per_minute,
            client_request_burst=burst,
            global_requests_per_minute=global_requests_per_minute,
            global_request_burst=global_burst,
            client_ip_header=client_ip_header,
        )
        return server.MumchitWSGIApplication(config)

    def test_wsgi_production_routes_are_api_only(self) -> None:
        app = self._wsgi_app()

        status, headers, health = call_wsgi(app, "/healthz")
        self.assertEqual(status, 200)
        self.assertTrue(health["ok"])
        self.assertEqual(headers["Cache-Control"], "no-store")
        self.assertEqual(FakeTossHandler.token_calls, 0)

        status, _, readiness = call_wsgi(app, "/readyz")
        self.assertEqual(status, 200)
        self.assertTrue(readiness["ready"])
        self.assertEqual(FakeTossHandler.token_calls, 0)

        for path in ("/", "/prototype-v2.html", "/server.py"):
            with self.subTest(path=path):
                status, _, payload = call_wsgi(app, path)
                self.assertEqual(status, 404)
                self.assertEqual(payload["error"]["code"], "not-found")

        status, _, payload = call_wsgi(app, "/api/market-monitor")
        self.assertEqual(status, 200)
        self.assertTrue(payload["ok"])

    def test_wsgi_rejects_methods_queries_and_rate_limit_abuse(self) -> None:
        app = self._wsgi_app(requests_per_minute=1, burst=1)

        status, headers, payload = call_wsgi(
            app,
            "/api/market-monitor",
            method="POST",
        )
        self.assertEqual(status, 405)
        self.assertEqual(headers["Allow"], "GET")
        self.assertEqual(payload["error"]["code"], "method-not-allowed")

        status, _, payload = call_wsgi(
            app,
            "/api/market-monitor",
            query="unused=true",
        )
        self.assertEqual(status, 404)
        self.assertEqual(payload["error"]["code"], "not-found")

        status, _, _ = call_wsgi(app, "/api/market-monitor")
        self.assertEqual(status, 200)
        status, headers, payload = call_wsgi(app, "/api/market-monitor")
        self.assertEqual(status, 429)
        self.assertEqual(payload["error"]["code"], "rate-limit-exceeded")
        self.assertGreaterEqual(int(headers["Retry-After"]), 1)

        status, _, payload = call_wsgi(
            app,
            "/api/market-monitor",
            remote_addr="203.0.113.5",
        )
        self.assertEqual(status, 200)
        self.assertTrue(payload["ok"])

    def test_wsgi_uses_only_configured_ingress_client_header(self) -> None:
        app = self._wsgi_app(
            requests_per_minute=1,
            burst=1,
            client_ip_header="Fly-Client-IP",
        )
        trusted_headers = {"Fly-Client-IP": "203.0.113.11"}

        status, _, _ = call_wsgi(
            app,
            "/api/market-monitor",
            headers=trusted_headers,
        )
        self.assertEqual(status, 200)
        status, _, _ = call_wsgi(
            app,
            "/api/market-monitor",
            remote_addr="203.0.113.12",
            headers=trusted_headers,
        )
        self.assertEqual(status, 429)

    def test_wsgi_invalid_trusted_header_falls_back_and_unconfigured_header_is_ignored(
        self,
    ) -> None:
        configured = self._wsgi_app(
            requests_per_minute=1,
            burst=1,
            client_ip_header="Fly-Client-IP",
        )
        invalid_header = {"Fly-Client-IP": "not-an-ip"}
        first_status, _, _ = call_wsgi(
            configured,
            "/api/market-monitor",
            remote_addr="198.51.100.21",
            headers=invalid_header,
        )
        second_status, _, _ = call_wsgi(
            configured,
            "/api/market-monitor",
            remote_addr="198.51.100.22",
            headers=invalid_header,
        )
        self.assertEqual((first_status, second_status), (200, 200))

        unconfigured = self._wsgi_app(requests_per_minute=1, burst=1)
        first_status, _, _ = call_wsgi(
            unconfigured,
            "/api/market-monitor",
            headers={"Fly-Client-IP": "203.0.113.20"},
        )
        second_status, _, _ = call_wsgi(
            unconfigured,
            "/api/market-monitor",
            headers={"Fly-Client-IP": "203.0.113.21"},
        )
        self.assertEqual((first_status, second_status), (200, 429))

    def test_wsgi_global_rate_limit_caps_unique_clients(self) -> None:
        app = self._wsgi_app(
            requests_per_minute=600,
            burst=100,
            global_requests_per_minute=1,
            global_burst=1,
        )

        first_status, _, _ = call_wsgi(
            app,
            "/api/market-monitor",
            remote_addr="198.51.100.31",
        )
        second_status, headers, payload = call_wsgi(
            app,
            "/api/market-monitor",
            remote_addr="198.51.100.32",
        )

        self.assertEqual(first_status, 200)
        self.assertEqual(second_status, 429)
        self.assertEqual(payload["error"]["code"], "global-rate-limit-exceeded")
        self.assertGreaterEqual(int(headers["Retry-After"]), 1)

    def test_wsgi_unexpected_error_is_correlated_without_secret_value(self) -> None:
        app = self._wsgi_app()

        def explode() -> dict[str, object]:
            raise RuntimeError("test-secret-must-not-be-logged")

        app.app_state.market_monitor = explode  # type: ignore[method-assign]
        with self.assertLogs("gunicorn.error", level="INFO") as captured:
            status, headers, payload = call_wsgi(app, "/api/market-monitor")

        combined = "\n".join(captured.output) + json.dumps(payload)
        self.assertEqual(status, 500)
        self.assertEqual(payload["error"]["code"], "internal-error")
        self.assertRegex(headers["X-Request-ID"], r"^[0-9a-f]{16}$")
        self.assertIn(headers["X-Request-ID"], combined)
        self.assertIn('"exceptionType":"RuntimeError"', combined)
        self.assertNotIn("test-secret-must-not-be-logged", combined)

    def test_rate_limiter_enforces_concurrent_burst_and_constant_time_eviction(self) -> None:
        limiter = server.ClientRateLimiter(requests_per_minute=60, burst=5)

        with ThreadPoolExecutor(max_workers=20) as executor:
            allowed = list(
                executor.map(
                    lambda _: limiter.check("198.51.100.40")[0],
                    range(20),
                )
            )
        self.assertEqual(sum(allowed), 5)

        for index in range(4097):
            limiter.check(f"client-{index}")
        self.assertEqual(len(limiter._buckets), 4096)
        self.assertNotIn("client-0", limiter._buckets)

    def test_concurrent_cold_wsgi_requests_share_one_upstream_fetch(self) -> None:
        app = self._wsgi_app(requests_per_minute=600, burst=100)

        def request(index: int) -> int:
            status, _, payload = call_wsgi(
                app,
                "/api/market-monitor",
                remote_addr=f"198.51.100.{index + 1}",
            )
            self.assertTrue(payload["ok"])
            return status

        with ThreadPoolExecutor(max_workers=20) as executor:
            statuses = list(executor.map(request, range(20)))

        self.assertEqual(statuses, [200] * 20)
        self.assertEqual(FakeTossHandler.token_calls, 1)
        self.assertEqual(
            len(FakeTossHandler.api_requests), EXPECTED_COLD_API_REQUESTS
        )

    def test_health_is_live_and_readiness_reflects_credentials_without_upstream_call(
        self,
    ) -> None:
        _, configured_url = self._proxy()
        with urlopen(f"{configured_url}/healthz", timeout=2) as response:
            health = json.load(response)
        with urlopen(f"{configured_url}/readyz", timeout=2) as response:
            readiness = json.load(response)

        self.assertTrue(health["ok"])
        self.assertEqual(health["service"], "mumchit-market-proxy")
        self.assertTrue(readiness["ready"])
        self.assertEqual(FakeTossHandler.token_calls, 0)
        self.assertEqual(FakeTossHandler.api_requests, [])

        _, unconfigured_url = self._proxy(configured=False)
        with urlopen(f"{unconfigured_url}/healthz", timeout=2) as response:
            self.assertTrue(json.load(response)["ok"])
        with self.assertRaises(HTTPError) as caught:
            urlopen(f"{unconfigured_url}/readyz", timeout=2)
        try:
            self.assertEqual(caught.exception.code, 503)
            self.assertFalse(json.load(caught.exception)["ready"])
        finally:
            caught.exception.close()

    def test_production_mode_does_not_serve_static_files(self) -> None:
        _, base_url = self._proxy(serve_prototype=False)
        for path in ("/", "/prototype-v2.html", "/server.py"):
            with self.subTest(path=path):
                with self.assertRaises(HTTPError) as caught:
                    urlopen(f"{base_url}{path}", timeout=2)
                try:
                    self.assertEqual(caught.exception.code, 404)
                finally:
                    caught.exception.close()

        with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
            self.assertTrue(json.load(response)["ok"])

    def test_market_monitor_returns_normalized_calendar_and_indices(self) -> None:
        _, base_url = self._proxy()
        with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
            payload = json.load(response)

        self.assertTrue(payload["ok"])
        self.assertEqual(payload["market"]["status"], "regular_market")
        self.assertTrue(payload["market"]["isTrading"])
        self.assertEqual(payload["fetchedAt"], payload["asOf"])
        self.assertEqual(
            [
                (row["symbol"], row["name"], row["lastPrice"])
                for row in payload["indices"]
            ],
            list(EXPECTED_INDICATORS),
        )
        self.assertFalse(payload["partial"])
        self.assertEqual(payload["warnings"], [])
        self.assertTrue(all(row["available"] for row in payload["indices"]))
        self.assertEqual(FakeTossHandler.token_calls, 1)

        benchmarks = {row["symbol"]: row for row in payload["benchmarks"]}
        self.assertEqual(list(benchmarks), ["KOSPI", "KOSDAQ"])
        self.assertEqual(benchmarks["KOSPI"]["lastPrice"], "2812.45")
        self.assertEqual(benchmarks["KOSPI"]["previousClose"], "2800")
        self.assertEqual(benchmarks["KOSPI"]["change"], "12.45")
        self.assertEqual(benchmarks["KOSPI"]["changeRate"], "0.004446")
        self.assertEqual(len(benchmarks["KOSPI"]["sparkline"]), 20)
        self.assertEqual(benchmarks["KOSPI"]["sparkline"][-1], "2812.45")

        exchange = payload["exchangeRate"]
        self.assertTrue(exchange["available"])
        self.assertEqual(exchange["pair"], "USD/KRW")
        self.assertEqual(exchange["rate"], "1380.5")

        global_assets = payload["globalAssets"]
        self.assertEqual(
            [row["key"] for row in global_assets],
            ["USD_KRW", *server.GLOBAL_ASSET_SPECS.keys()],
        )
        self.assertEqual(global_assets[0]["representation"], "reference_rate")
        self.assertEqual(global_assets[0]["lastPrice"], "1380.5")
        self.assertEqual(
            [row["instrumentSymbol"] for row in global_assets[1:]],
            list(GLOBAL_TICKERS),
        )
        self.assertTrue(all(row["available"] for row in global_assets))
        self.assertTrue(all(len(row["sparkline"]) == 20 for row in global_assets[1:]))
        self.assertTrue(all(row["representation"] != "exact" for row in global_assets))

        flows = {row["symbol"]: row for row in payload["investorFlows"]}
        self.assertEqual(flows["KOSPI"]["individual"]["netAmount"], "-150000000000")
        self.assertEqual(flows["KOSPI"]["foreigner"]["netAmount"], "150000000000")
        self.assertEqual(flows["KOSPI"]["institution"]["netAmount"], "-80000000000")

        rankings = payload["rankings"]
        self.assertEqual(len(rankings["tradingAmount"]["rows"]), 5)
        self.assertEqual(len(rankings["gainers"]["rows"]), 3)
        self.assertEqual(len(rankings["losers"]["rows"]), 3)
        self.assertEqual(
            rankings["tradingAmount"]["rows"][0]["name"], "삼성전자"
        )

        paths = [path for path, _headers in FakeTossHandler.api_requests]
        self.assertIn("/api/v1/market-calendar/KR", paths)
        indicator_paths = [
            path
            for path in paths
            if urlsplit(path).path == "/api/v1/market-indicators/prices"
            and "KR_BOND" not in path
        ]
        self.assertEqual(len(indicator_paths), 1)
        self.assertEqual(
            parse_qs(urlsplit(indicator_paths[0]).query),
            {
                "symbols": [
                    ",".join(
                        symbol
                        for symbol, _name, _price in EXPECTED_INDICATORS
                    )
                ]
            },
        )
        global_price_paths = [
            path
            for path in paths
            if urlsplit(path).path == "/api/v1/prices"
        ]
        self.assertEqual(len(global_price_paths), 1)
        self.assertEqual(
            parse_qs(urlsplit(global_price_paths[0]).query),
            {"symbols": [",".join(GLOBAL_TICKERS)]},
        )
        ranking_queries = [
            parse_qs(urlsplit(path).query)
            for path in paths
            if urlsplit(path).path == "/api/v1/rankings"
        ]
        self.assertCountEqual(
            [query["type"][0] for query in ranking_queries],
            list(RANKING_SYMBOLS),
        )
        self.assertTrue(
            all(query["marketCountry"] == ["KR"] for query in ranking_queries)
        )
        self.assertTrue(
            all(query["excludeInvestmentCaution"] == ["true"] for query in ranking_queries)
        )
        for _path, headers in FakeTossHandler.api_requests:
            self.assertNotIn("X-Tossinvest-Account", headers)

    def test_market_indicator_order_is_stable_when_upstream_rows_are_reversed(self) -> None:
        FakeTossHandler.indicator_rows = list(reversed(complete_indicator_rows()))
        _, base_url = self._proxy()
        with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
            payload = json.load(response)

        self.assertEqual(
            [row["symbol"] for row in payload["indices"]],
            [symbol for symbol, _name, _price in EXPECTED_INDICATORS],
        )
        self.assertFalse(payload["partial"])

    def test_market_monitor_uses_server_cache(self) -> None:
        _, base_url = self._proxy()
        for _ in range(2):
            with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
                self.assertTrue(json.load(response)["ok"])

        self.assertEqual(FakeTossHandler.token_calls, 1)
        self.assertEqual(
            len(FakeTossHandler.api_requests), EXPECTED_COLD_API_REQUESTS
        )

    def test_optional_sections_use_longer_component_caches(self) -> None:
        _, base_url = self._proxy(market_cache_seconds=0)
        for _ in range(2):
            with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
                payload = json.load(response)
                self.assertFalse(payload["partial"])

        paths = [urlsplit(path).path for path, _headers in FakeTossHandler.api_requests]
        self.assertEqual(paths.count("/api/v1/market-calendar/KR"), 2)
        self.assertEqual(paths.count("/api/v1/market-indicators/prices"), 3)
        self.assertEqual(paths.count("/api/v1/prices"), 1)
        self.assertEqual(paths.count("/api/v1/exchange-rate"), 1)
        self.assertEqual(paths.count("/api/v1/rankings"), 3)
        self.assertEqual(paths.count("/api/v1/stocks"), 1)
        self.assertEqual(paths.count("/api/v1/candles"), len(GLOBAL_TICKERS))
        self.assertEqual(
            sum(
                path.endswith("/candles") and "/market-indicators/" in path
                for path in paths
            ),
            2,
        )
        self.assertEqual(
            sum(path.endswith("/investor-trading") for path in paths),
            2,
        )
        self.assertEqual(
            len(FakeTossHandler.api_requests), EXPECTED_COLD_API_REQUESTS + 2
        )

    def test_optional_failures_keep_core_and_return_deterministic_unavailable_shapes(
        self,
    ) -> None:
        FakeTossHandler.optional_failures = {
            "benchmark:KOSDAQ",
            "exchange-rate",
            "global-prices",
            "global-chart:VIXY",
            "investor-flow:KOSPI",
            "ranking:TOP_LOSERS",
            "stock-names",
        }
        _, base_url = self._proxy()
        with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
            payload = json.load(response)

        self.assertTrue(payload["ok"])
        self.assertEqual(payload["market"]["status"], "regular_market")
        self.assertTrue(all(row["available"] for row in payload["indices"]))
        self.assertTrue(payload["partial"])
        self.assertEqual(
            payload["warnings"],
            [
                "benchmarks.kosdaq",
                "exchange-rate",
                "global.prices",
                "global.charts.VIX",
                "investor-flows.kospi",
                "rankings.losers",
                "rankings.names",
            ],
        )

        benchmarks = {row["symbol"]: row for row in payload["benchmarks"]}
        self.assertTrue(benchmarks["KOSPI"]["available"])
        self.assertEqual(
            benchmarks["KOSDAQ"], server.TossClient._unavailable_benchmark("KOSDAQ")
        )
        self.assertEqual(
            payload["exchangeRate"], server.TossClient._unavailable_exchange_rate()
        )
        self.assertEqual(len(payload["globalAssets"]), 8)
        self.assertTrue(all(not row["available"] for row in payload["globalAssets"]))
        flows = {row["symbol"]: row for row in payload["investorFlows"]}
        self.assertFalse(flows["KOSPI"]["available"])
        self.assertIsNone(flows["KOSPI"]["individual"]["netAmount"])
        self.assertTrue(flows["KOSDAQ"]["available"])
        self.assertTrue(payload["rankings"]["tradingAmount"]["available"])
        self.assertFalse(payload["rankings"]["losers"]["available"])
        self.assertEqual(
            payload["rankings"]["tradingAmount"]["rows"][0]["name"],
            "005930",
        )

    def test_malformed_optional_decimal_rows_are_rejected_without_echoing_values(
        self,
    ) -> None:
        malformed_candles = benchmark_candles("KOSPI")
        malformed_candles[0]["closePrice"] = "NaN"
        malformed_flow = investor_flow_record()
        malformed_flow["foreigner"] = {
            "buyAmount": "0",
            "sellAmount": "999999999999999999999999999999",
        }
        malformed_ranking = ranking_payload("TOP_GAINERS")
        malformed_ranking["result"]["rankings"][0]["price"]["changeRate"] = "Infinity"
        FakeTossHandler.response_overrides = {
            "benchmark:KOSPI": {
                "result": {"candles": malformed_candles, "nextBefore": None}
            },
            "exchange-rate": {
                "result": {
                    "baseCurrency": "USD",
                    "quoteCurrency": "KRW",
                    "rate": "NaN",
                    "midRate": "1375",
                    "basisPoint": "40",
                    "rateChangeType": "UP",
                    "validFrom": "2026-09-01T15:30:00+09:00",
                    "validUntil": "2026-09-01T15:31:00+09:00",
                }
            },
            "investor-flow:KOSDAQ": {
                "result": {"records": [malformed_flow], "nextUntil": None}
            },
            "ranking:TOP_GAINERS": malformed_ranking,
        }
        _, base_url = self._proxy()
        with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
            payload = json.load(response)

        self.assertEqual(
            payload["warnings"],
            [
                "benchmarks.kospi",
                "exchange-rate",
                "investor-flows.kosdaq",
                "rankings.gainers",
            ],
        )
        self.assertFalse(payload["benchmarks"][0]["available"])
        self.assertFalse(payload["exchangeRate"]["available"])
        self.assertFalse(payload["investorFlows"][1]["available"])
        self.assertFalse(payload["rankings"]["gainers"]["available"])
        serialized = json.dumps(payload)
        self.assertNotIn("NaN", serialized)
        self.assertNotIn("Infinity", serialized)
        self.assertNotIn("999999999999999999999999999999", serialized)

    def test_access_token_is_refreshed_once_after_401(self) -> None:
        FakeTossHandler.reject_indicator_once = True
        _, base_url = self._proxy()
        with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
            payload = json.load(response)

        self.assertTrue(payload["ok"])
        self.assertEqual(FakeTossHandler.token_calls, 2)

    def test_oauth_403_is_long_negative_cached_and_client_error_is_safe(self) -> None:
        FakeTossHandler.token_failure_status = 403
        FakeTossHandler.token_failure_payload = {
            "error": "access_denied",
            "error_description": "IP address not allowed: test-secret",
        }
        _, base_url = self._proxy()

        responses: list[tuple[dict[str, str], dict[str, object]]] = []
        for _ in range(2):
            with self.assertRaises(HTTPError) as caught:
                urlopen(f"{base_url}/api/market-monitor", timeout=2)
            try:
                self.assertEqual(caught.exception.code, 502)
                headers = dict(caught.exception.headers.items())
                payload = json.load(caught.exception)
            finally:
                caught.exception.close()
            responses.append((headers, payload))

        self.assertEqual(FakeTossHandler.token_calls, 1)
        self.assertGreaterEqual(int(responses[0][0]["Retry-After"]), 300)
        self.assertGreaterEqual(int(responses[1][0]["Retry-After"]), 1)
        self.assertLessEqual(int(responses[1][0]["Retry-After"]), 300)
        for headers, payload in responses:
            self.assertIn("Retry-After", headers)
            serialized = json.dumps(payload)
            self.assertEqual(
                payload["error"]["message"],
                "토스증권 API가 요청을 처리하지 못했습니다.",
            )
            self.assertNotIn("IP address not allowed", serialized)
            self.assertNotIn("test-secret", serialized)

    def test_upstream_redirect_is_rejected_without_forwarding_bearer_token(self) -> None:
        capture = ThreadingHTTPServer(("127.0.0.1", 0), RedirectCaptureHandler)
        self._start(capture)
        capture_port = capture.server_address[1]
        FakeTossHandler.calendar_redirect_location = (
            f"http://127.0.0.1:{capture_port}/capture"
        )

        _, base_url = self._proxy()
        with self.assertRaises(HTTPError) as caught:
            urlopen(f"{base_url}/api/market-monitor", timeout=2)
        try:
            self.assertEqual(caught.exception.code, 502)
            payload = json.load(caught.exception)
        finally:
            caught.exception.close()

        self.assertEqual(payload["error"]["code"], "toss-upstream-error")
        self.assertIsNone(RedirectCaptureHandler.authorization)

    def test_missing_credentials_returns_safe_503(self) -> None:
        _, base_url = self._proxy(configured=False)
        with self.assertRaises(HTTPError) as caught:
            urlopen(f"{base_url}/api/market-monitor", timeout=2)

        self.assertEqual(caught.exception.code, 503)
        try:
            payload = json.load(caught.exception)
        finally:
            caught.exception.close()
        self.assertEqual(payload["error"]["code"], "toss-not-configured")
        self.assertNotIn("test-secret", json.dumps(payload))

    def test_root_serves_the_prototype(self) -> None:
        _, base_url = self._proxy(configured=False)
        with urlopen(f"{base_url}/", timeout=2) as response:
            body = response.read().decode("utf-8")
        self.assertIn("멈칫멈칫", body)

    def test_partial_indices_have_stable_explicit_contract(self) -> None:
        indicator_rows = complete_indicator_rows()
        indicator_rows[0]["timestamp"] = None
        indicator_rows[1]["lastPrice"] = "not-a-number"
        FakeTossHandler.indicator_rows = indicator_rows
        _, base_url = self._proxy()
        with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
            payload = json.load(response)

        self.assertTrue(payload["ok"])
        self.assertTrue(payload["partial"])
        self.assertEqual(
            [row["symbol"] for row in payload["indices"]],
            [symbol for symbol, _name, _price in EXPECTED_INDICATORS],
        )
        rows = {row["symbol"]: row for row in payload["indices"]}
        self.assertTrue(rows["KOSPI"]["available"])
        self.assertIsNone(rows["KOSPI"]["timestamp"])
        self.assertFalse(rows["KOSDAQ"]["available"])
        self.assertIsNone(rows["KOSDAQ"]["lastPrice"])
        self.assertIsNone(rows["KOSDAQ"]["timestamp"])

    def test_all_invalid_indices_keep_calendar_with_partial_placeholders(self) -> None:
        FakeTossHandler.indicator_rows = [
            {"symbol": "KOSPI", "timestamp": None, "lastPrice": "NaN"},
            {"symbol": "KOSDAQ", "timestamp": None, "lastPrice": ""},
        ]
        _, base_url = self._proxy()
        with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
            payload = json.load(response)

        self.assertTrue(payload["ok"])
        self.assertTrue(payload["partial"])
        self.assertEqual(len(payload["indices"]), len(EXPECTED_INDICATORS))
        self.assertEqual(
            [row["symbol"] for row in payload["indices"]],
            [symbol for symbol, _name, _price in EXPECTED_INDICATORS],
        )
        self.assertTrue(all(not row["available"] for row in payload["indices"]))
        self.assertTrue(all(row["lastPrice"] is None for row in payload["indices"]))
        self.assertTrue(all(row["timestamp"] is None for row in payload["indices"]))

    def test_duplicate_expected_symbol_is_marked_unavailable(self) -> None:
        indicator_rows = complete_indicator_rows()
        indicator_rows.insert(
            1,
            {"symbol": "KOSPI", "timestamp": None, "lastPrice": "2813.00"},
        )
        FakeTossHandler.indicator_rows = indicator_rows
        _, base_url = self._proxy()
        with urlopen(f"{base_url}/api/market-monitor", timeout=2) as response:
            payload = json.load(response)

        rows = {row["symbol"]: row for row in payload["indices"]}
        self.assertTrue(payload["partial"])
        self.assertEqual(len(payload["indices"]), len(EXPECTED_INDICATORS))
        self.assertFalse(rows["KOSPI"]["available"])
        self.assertIsNone(rows["KOSPI"]["lastPrice"])
        self.assertIsNone(rows["KOSPI"]["timestamp"])
        self.assertTrue(rows["KOSDAQ"]["available"])
        self.assertTrue(
            all(
                rows[symbol]["available"]
                for symbol, _name, _price in EXPECTED_INDICATORS[1:]
            )
        )

    def test_static_get_and_head_block_project_files_and_traversal(self) -> None:
        _, base_url = self._proxy(configured=False)
        blocked_paths = (
            "/.env.example",
            "/%2eenv",
            "/server.py",
            "/docs/SCHEME.md",
            "/prototype/%2e%2e/server.py",
            "/prototype/",
            "/%00",
            "/safe%5C..%5Cserver.py",
        )
        for path in blocked_paths:
            for method in ("GET", "HEAD"):
                with self.subTest(path=path, method=method):
                    request = Request(f"{base_url}{path}", method=method)
                    with self.assertRaises(HTTPError) as caught:
                        urlopen(request, timeout=2)
                    try:
                        self.assertEqual(caught.exception.code, 404)
                    finally:
                        caught.exception.close()

    def test_static_head_matches_get_and_cors_stays_closed(self) -> None:
        _, base_url = self._proxy(configured=False)
        with urlopen(f"{base_url}/", timeout=2) as response:
            get_body = response.read()
            get_length = response.headers["Content-Length"]
            self.assertIsNone(response.headers.get("Access-Control-Allow-Origin"))

        request = Request(f"{base_url}/api/market-monitor", method="HEAD")
        with self.assertRaises(HTTPError) as caught:
            urlopen(request, timeout=2)
        try:
            self.assertEqual(caught.exception.code, 405)
            self.assertEqual(caught.exception.headers.get("Allow"), "GET")
            self.assertEqual(caught.exception.read(), b"")
        finally:
            caught.exception.close()

        request = Request(f"{base_url}/", method="HEAD")
        with urlopen(request, timeout=2) as response:
            self.assertEqual(response.read(), b"")
            self.assertEqual(response.headers["Content-Length"], get_length)
            self.assertEqual(int(get_length), len(get_body))
            self.assertIsNone(response.headers.get("Access-Control-Allow-Origin"))

    def test_static_symlink_and_dotfile_are_rejected_but_regular_asset_is_served(self) -> None:
        with tempfile.TemporaryDirectory() as temp_dir:
            temp_root = Path(temp_dir)
            prototype_root = temp_root / "prototype"
            prototype_root.mkdir()
            (prototype_root / "prototype-v2.html").write_text("멈칫멈칫", encoding="utf-8")
            (prototype_root / ".secret").write_text("never-serve", encoding="utf-8")
            assets = prototype_root / "assets"
            assets.mkdir()
            (assets / "safe.txt").write_text("safe-asset", encoding="utf-8")
            outside = temp_root / "outside.txt"
            outside.write_text("outside-secret", encoding="utf-8")
            link = prototype_root / "escape.txt"
            try:
                link.symlink_to(outside)
            except OSError as exc:
                self.skipTest(f"symlink unavailable: {exc}")

            _, base_url = self._proxy(
                configured=False,
                static_directory=prototype_root,
            )
            for path in ("/.secret", "/escape.txt", "/prototype/escape.txt"):
                for method in ("GET", "HEAD"):
                    with self.subTest(path=path, method=method):
                        request = Request(f"{base_url}{path}", method=method)
                        with self.assertRaises(HTTPError) as caught:
                            urlopen(request, timeout=2)
                        try:
                            self.assertEqual(caught.exception.code, 404)
                        finally:
                            caught.exception.close()

            with urlopen(f"{base_url}/assets/safe.txt", timeout=2) as response:
                self.assertEqual(response.read(), b"safe-asset")
            with urlopen(f"{base_url}/prototype/prototype-v2.html", timeout=2) as response:
                self.assertEqual(response.read().decode("utf-8"), "멈칫멈칫")


class MarketSummaryTests(unittest.TestCase):
    def test_holiday_points_to_next_business_session(self) -> None:
        now = datetime(2026, 9, 1, 12, 0, tzinfo=server.SEOUL)
        calendar = {
            "today": {"date": "2026-09-01", "integrated": None},
            "nextBusinessDay": {
                "date": "2026-09-02",
                "integrated": {
                    "preMarket": None,
                    "regularMarket": {
                        "startTime": "2026-09-02T09:00:00+09:00",
                        "endTime": "2026-09-02T15:30:00+09:00",
                    },
                    "afterMarket": None,
                },
            },
        }

        summary = server.summarize_market(calendar, now)

        self.assertEqual(summary["status"], "closed")
        self.assertFalse(summary["isTrading"])
        self.assertEqual(summary["nextTransitionAt"], "2026-09-02T09:00:00+09:00")


class SequenceMarketClient:
    def __init__(self, responses: list[dict[str, object] | Exception]) -> None:
        self.responses = responses
        self.fetch_calls = 0

    def fetch_market_monitor(self) -> dict[str, object]:
        self.fetch_calls += 1
        response = self.responses.pop(0)
        if isinstance(response, Exception):
            raise response
        return response


def cached_market_payload() -> dict[str, object]:
    now = datetime.now(server.SEOUL)
    start = (now - timedelta(hours=1)).isoformat(timespec="seconds")
    end = (now + timedelta(hours=1)).isoformat(timespec="seconds")
    tomorrow = now + timedelta(days=1)
    next_start = tomorrow.replace(hour=9, minute=0, second=0, microsecond=0).isoformat()
    next_end = tomorrow.replace(hour=15, minute=30, second=0, microsecond=0).isoformat()
    calendar = {
        "today": {
            "date": now.date().isoformat(),
            "integrated": {
                "preMarket": None,
                "regularMarket": {"startTime": start, "endTime": end},
                "afterMarket": None,
            },
        },
        "previousBusinessDay": {
            "date": (now - timedelta(days=1)).date().isoformat(),
            "integrated": None,
        },
        "nextBusinessDay": {
            "date": tomorrow.date().isoformat(),
            "integrated": {
                "preMarket": None,
                "regularMarket": {"startTime": next_start, "endTime": next_end},
                "afterMarket": None,
            },
        },
    }
    return {
        "ok": True,
        "source": "toss-securities-open-api",
        "asOf": now.isoformat(timespec="seconds"),
        "market": {"status": "deliberately-wrong"},
        "calendar": calendar,
        "indices": [
            {
                "symbol": symbol,
                "name": name,
                "lastPrice": last_price,
                "timestamp": None,
                "available": True,
            }
            for symbol, name, last_price in EXPECTED_INDICATORS
        ],
        "partial": False,
        "stale": False,
    }


class CacheAndConfigTests(unittest.TestCase):
    def test_production_environment_uses_platform_port_and_safe_defaults(self) -> None:
        with patch.dict(
            os.environ,
            {
                "TOSS_CLIENT_ID": "test-client",
                "TOSS_CLIENT_SECRET": "test-secret",
                "MUMCHIT_PRODUCTION": "true",
                "PORT": "8080",
            },
            clear=True,
        ):
            config = server.Config.from_env()

        config.validate_for_startup()
        self.assertTrue(config.production)
        self.assertEqual(config.host, "0.0.0.0")
        self.assertEqual(config.port, 8080)
        self.assertFalse(config.serve_prototype)
        self.assertTrue(config.require_credentials)

    def test_production_cannot_use_the_stdlib_server_entry_point(self) -> None:
        config = server.Config(
            client_id="test-client",
            client_secret="test-secret",
            host="0.0.0.0",
            port=8080,
            production=True,
            serve_prototype=False,
            require_credentials=True,
        )

        with self.assertRaisesRegex(ValueError, "Gunicorn WSGI"):
            server.create_server(config)

    def test_config_repr_hides_credentials(self) -> None:
        rendered = repr(
            server.Config(
                client_id="sensitive-client-id",
                client_secret="sensitive-client-secret",
            )
        )
        self.assertNotIn("sensitive-client-id", rendered)
        self.assertNotIn("sensitive-client-secret", rendered)

    def test_runtime_configs_keep_single_process_state_and_health_capacity(self) -> None:
        root = Path(__file__).resolve().parents[1]
        gunicorn_config = runpy.run_path(str(root / "gunicorn.conf.py"))
        with (root / "fly.toml").open("rb") as source:
            fly_config = tomllib.load(source)

        hard_limit = fly_config["http_service"]["concurrency"]["hard_limit"]
        self.assertEqual(gunicorn_config["workers"], 1)
        self.assertEqual(gunicorn_config["max_requests"], 0)
        self.assertGreater(gunicorn_config["threads"], hard_limit)

    def test_startup_validation_rejects_partial_or_required_credentials(self) -> None:
        invalid_configs = (
            server.Config(client_id="only-id", client_secret=""),
            server.Config(client_id="", client_secret="only-secret"),
            server.Config(
                client_id="",
                client_secret="",
                require_credentials=True,
            ),
        )
        for config in invalid_configs:
            with self.subTest(config=config):
                with self.assertRaises(ValueError):
                    config.validate_for_startup()

    def test_invalid_boolean_environment_value_fails_closed(self) -> None:
        with patch.dict(
            os.environ,
            {"MUMCHIT_PRODUCTION": "sometimes"},
            clear=True,
        ):
            with self.assertRaises(ValueError):
                server.Config.from_env()

    def test_production_rejects_invalid_port_numbers_and_local_alias(self) -> None:
        invalid_environments = (
            {"PORT": "abc"},
            {"PORT": "8080.5"},
            {"PORT": "0"},
            {"PORT": "70000"},
            {"PORT": "8080", "MUMCHIT_PORT": "4173"},
        )
        for extra_environment in invalid_environments:
            environment = {
                "TOSS_CLIENT_ID": "test-client",
                "TOSS_CLIENT_SECRET": "test-secret",
                "MUMCHIT_PRODUCTION": "true",
                **extra_environment,
            }
            with self.subTest(environment=extra_environment):
                with patch.dict(os.environ, environment, clear=True):
                    with self.assertRaises(ValueError):
                        server.Config.from_env()

    def test_production_safety_invariants_cannot_be_overridden(self) -> None:
        invalid_overrides = (
            {"MUMCHIT_HOST": "127.0.0.1"},
            {"MUMCHIT_SERVE_PROTOTYPE": "true"},
            {"MUMCHIT_REQUIRE_CREDENTIALS": "false"},
        )
        for override in invalid_overrides:
            environment = {
                "TOSS_CLIENT_ID": "test-client",
                "TOSS_CLIENT_SECRET": "test-secret",
                "MUMCHIT_PRODUCTION": "true",
                "PORT": "8080",
                **override,
            }
            with self.subTest(override=override):
                with self.assertRaises(ValueError):
                    with patch.dict(os.environ, environment, clear=True):
                        config = server.Config.from_env()
                        config.validate_for_startup()

    def test_production_numeric_tuning_is_strict(self) -> None:
        environment = {
            "TOSS_CLIENT_ID": "test-client",
            "TOSS_CLIENT_SECRET": "test-secret",
            "MUMCHIT_PRODUCTION": "true",
            "PORT": "8080",
            "MUMCHIT_UPSTREAM_TIMEOUT_SECONDS": "NaN",
        }
        with patch.dict(os.environ, environment, clear=True):
            with self.assertRaises(ValueError):
                server.Config.from_env()

    def test_stale_cache_recomputes_market_and_respects_retry_after(self) -> None:
        config = server.Config(
            client_id="test-client",
            client_secret="test-secret",
            api_base_url="http://127.0.0.1:1",
            market_cache_seconds=0,
            stale_cache_seconds=300,
            retry_backoff_seconds=3,
        )
        app_state = server.AppState(config)
        sequence = SequenceMarketClient(
            [
                cached_market_payload(),
                server.TossProxyError(
                    "rate-limit-exceeded",
                    "slow down",
                    http_status=503,
                    upstream_status=429,
                    retry_after="20",
                ),
            ]
        )
        app_state.client = sequence  # type: ignore[assignment]

        first = app_state.market_monitor()
        stale = app_state.market_monitor()
        during_backoff = app_state.market_monitor()

        self.assertEqual(first["market"]["status"], "regular_market")
        self.assertTrue(stale["stale"])
        self.assertEqual(stale["market"]["status"], "regular_market")
        self.assertEqual(stale["retryAfterSeconds"], 20)
        self.assertTrue(during_backoff["stale"])
        self.assertLessEqual(during_backoff["retryAfterSeconds"], 20)
        self.assertEqual(sequence.fetch_calls, 2)

    def test_auth_backoff_has_five_minute_floor_without_changing_other_errors(
        self,
    ) -> None:
        cases = (
            (401, None, 300.0),
            (403, "10", 300.0),
            (403, "600", 600.0),
            (429, "20", 20.0),
            (500, None, 3.0),
            (503, "45", 45.0),
            (503, "9" * 5_000, 3.0),
        )
        for upstream_status, retry_after, expected in cases:
            with self.subTest(
                upstream_status=upstream_status,
                retry_after=retry_after,
            ):
                error = server.TossProxyError(
                    "test-upstream-error",
                    "safe message",
                    upstream_status=upstream_status,
                    retry_after=retry_after,
                )
                self.assertEqual(
                    server._retry_delay_for_error(error, 3.0),
                    expected,
                )

    def test_failure_without_cache_is_negative_cached_during_backoff(self) -> None:
        config = server.Config(
            client_id="test-client",
            client_secret="test-secret",
            api_base_url="http://127.0.0.1:1",
            retry_backoff_seconds=10,
        )
        app_state = server.AppState(config)
        sequence = SequenceMarketClient(
            [server.TossProxyError("toss-unavailable", "unavailable")]
        )
        app_state.client = sequence  # type: ignore[assignment]

        for _ in range(2):
            with self.assertRaises(server.TossProxyError) as caught:
                app_state.market_monitor()
            self.assertIsNotNone(caught.exception.retry_after)
        self.assertEqual(sequence.fetch_calls, 1)

    def test_environment_cannot_override_official_toss_host(self) -> None:
        with patch.dict(
            os.environ,
            {
                "TOSS_CLIENT_ID": "test-client",
                "TOSS_CLIENT_SECRET": "test-secret",
                "TOSS_API_BASE_URL": "http://attacker.invalid",
            },
        ):
            config = server.Config.from_env()

        self.assertEqual(config.api_base_url, server.DEFAULT_TOSS_API_BASE_URL)


if __name__ == "__main__":
    unittest.main()
