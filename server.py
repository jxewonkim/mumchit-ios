#!/usr/bin/env python3
"""멈칫멈칫 정적 프로토타입과 토스증권 시장 모니터 API를 제공한다.

브라우저에는 Toss client secret이나 access token을 절대 전달하지 않는다.
외부 패키지 없이 Python 표준 라이브러리만 사용한다.
"""

from __future__ import annotations

import ipaddress
import json
import logging
import math
import os
import re
import secrets
import shutil
import stat
import threading
import time
from copy import deepcopy
from collections import OrderedDict
from collections.abc import Callable, Iterable
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass, field
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP, localcontext
from email.utils import parsedate_to_datetime
from functools import partial
from http import HTTPStatus
from http.client import HTTPException
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import unquote, urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener
from zoneinfo import ZoneInfo


SEOUL = ZoneInfo("Asia/Seoul")
DEFAULT_TOSS_API_BASE_URL = "https://openapi.tossinvest.com"
# 삽입 순서는 토스 다건 조회와 정규화된 `indices` 응답의 공개 순서다.
MARKET_INDICATOR_NAMES = {
    "KOSPI": "코스피",
    "KOSDAQ": "코스닥",
}
BENCHMARK_NAMES = {
    "KOSPI": "코스피",
    "KOSDAQ": "코스닥",
}
# 토스 Open API가 제공하지 않는 해외 지수·선물·현물 가격을 지수인 것처럼
# 표시하지 않는다. 같은 API에서 조회 가능한 미국 상장 추종 상품을 명시적인
# 대용지표로 제공하며, 앱은 ticker와 representation을 항상 함께 노출한다.
GLOBAL_ASSET_SPECS = OrderedDict(
    (
        (
            "VIX",
            {
                "name": "VIX 단기선물 ETF",
                "ticker": "VIXY",
                "instrumentName": "VIXY · VIX 단기선물 추종",
                "representation": "tracking_etf",
            },
        ),
        (
            "NASDAQ_FUTURES",
            {
                "name": "나스닥100 ETF",
                "ticker": "QQQ",
                "instrumentName": "QQQ · 나스닥100 추종",
                "representation": "directional_proxy",
            },
        ),
        (
            "NASDAQ",
            {
                "name": "나스닥 종합 ETF",
                "ticker": "ONEQ",
                "instrumentName": "ONEQ · 종합지수 추종 ETF",
                "representation": "tracking_etf",
            },
        ),
        (
            "SP500",
            {
                "name": "S&P 500 ETF",
                "ticker": "SPY",
                "instrumentName": "SPY · 지수 추종 ETF",
                "representation": "tracking_etf",
            },
        ),
        (
            "SOX",
            {
                "name": "필라델피아 반도체 ETF",
                "ticker": "SOXQ",
                "instrumentName": "SOXQ · PHLX 반도체지수 추종",
                "representation": "tracking_etf",
            },
        ),
        (
            "BITCOIN",
            {
                "name": "비트코인 현물 ETF",
                "ticker": "IBIT",
                "instrumentName": "IBIT · 비트코인 현물 ETF",
                "representation": "tracking_etf",
            },
        ),
        (
            "GOLD",
            {
                "name": "금 현물 ETF",
                "ticker": "GLD",
                "instrumentName": "GLD · 금 현물 추종 ETF",
                "representation": "tracking_etf",
            },
        ),
    )
)
RANKING_SPECS = {
    "tradingAmount": ("MARKET_TRADING_AMOUNT", "realtime", 5),
    "gainers": ("TOP_GAINERS", "1d", 3),
    "losers": ("TOP_LOSERS", "1d", 3),
}
OPTIONAL_SECTION_TTLS = {
    "benchmark": 60.0,
    "exchange-rate": 60.0,
    "global-price": 5.0,
    "global-chart": 60.0,
    "investor-flow": 60.0,
    "ranking": 30.0,
}
OPTIONAL_FAILURE_RETRY_SECONDS = 30.0
AUTH_FAILURE_RETRY_SECONDS = 5 * 60.0
STOCK_NAME_CACHE_SECONDS = 24 * 60 * 60.0
MAX_UPSTREAM_BODY_BYTES = 1_000_000
# Gunicorn의 error logger를 사용하면 별도 전역 logging 설정 없이도 구조화 로그가
# 컨테이너 stdout에 남고, 기본 access log처럼 클라이언트 IP를 기록하지 않는다.
LOGGER = logging.getLogger("gunicorn.error")


def _is_valid_index_price(value: Any) -> bool:
    if not isinstance(value, str) or not value.strip() or len(value) > 30:
        return False
    try:
        number = Decimal(value)
    except InvalidOperation:
        return False
    return number.is_finite() and number > 0


def _decimal_value(
    value: Any,
    *,
    minimum: Decimal | None = None,
    integer: bool = False,
) -> Decimal | None:
    if not isinstance(value, str):
        return None
    normalized = value.strip()
    if not normalized or len(normalized) > 30:
        return None
    try:
        number = Decimal(normalized)
    except InvalidOperation:
        return None
    if not number.is_finite() or (minimum is not None and number < minimum):
        return None
    if integer and number != number.to_integral_value():
        return None
    return number


def _decimal_text(value: Decimal, *, places: int | None = None) -> str:
    if places is not None:
        quantum = Decimal(1).scaleb(-places)
        with localcontext() as context:
            context.prec = 80
            value = value.quantize(quantum, rounding=ROUND_HALF_UP)
    rendered = format(value, "f")
    if "." in rendered:
        rendered = rendered.rstrip("0").rstrip(".")
    if rendered in {"", "-0"}:
        return "0"
    return rendered


def _validated_decimal_text(
    value: Any,
    *,
    minimum: Decimal | None = None,
    integer: bool = False,
) -> str | None:
    number = _decimal_value(value, minimum=minimum, integer=integer)
    if number is None:
        return None
    return str(value).strip()


def _valid_datetime_text(value: Any) -> str | None:
    if not isinstance(value, str) or not value or len(value) > 64:
        return None
    try:
        parsed = datetime.fromisoformat(value)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        return None
    return value


def _valid_date_text(value: Any) -> str | None:
    if not isinstance(value, str) or len(value) != 10:
        return None
    try:
        datetime.strptime(value, "%Y-%m-%d")
    except ValueError:
        return None
    return value


def _number_from_env(
    name: str,
    default: float,
    minimum: float,
    maximum: float,
    *,
    strict: bool = False,
) -> float:
    raw = os.getenv(name, "").strip()
    if not raw:
        return default
    try:
        value = float(raw)
    except ValueError:
        if strict:
            raise ValueError(f"{name} must be a number") from None
        return default
    if not math.isfinite(value) or not minimum <= value <= maximum:
        if strict:
            raise ValueError(f"{name} must be between {minimum} and {maximum}")
        return default
    return value


def _integer_from_env(
    name: str,
    default: int,
    minimum: int,
    maximum: int,
) -> int:
    raw = os.getenv(name, "").strip()
    if not raw:
        return default
    if not re.fullmatch(r"[0-9]+", raw):
        raise ValueError(f"{name} must be an integer")
    value = int(raw)
    if not minimum <= value <= maximum:
        raise ValueError(f"{name} must be between {minimum} and {maximum}")
    return value


def _boolean_from_env(name: str, default: bool) -> bool:
    raw = os.getenv(name, "").strip().lower()
    if not raw:
        return default
    if raw in {"1", "true", "yes", "on"}:
        return True
    if raw in {"0", "false", "no", "off"}:
        return False
    raise ValueError(f"{name} must be a boolean")


def _safe_identifier(
    value: Any,
    *,
    fallback: str | None,
    max_length: int,
) -> str | None:
    if not isinstance(value, str):
        return fallback
    normalized = value.strip()
    if (
        not normalized
        or len(normalized) > max_length
        or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:-]*", normalized)
    ):
        return fallback
    return normalized


@dataclass(frozen=True)
class Config:
    client_id: str = field(repr=False)
    client_secret: str = field(repr=False)
    api_base_url: str = DEFAULT_TOSS_API_BASE_URL
    host: str = "127.0.0.1"
    port: int = 4173
    upstream_timeout_seconds: float = 8.0
    market_cache_seconds: float = 5.0
    stale_cache_seconds: float = 300.0
    retry_backoff_seconds: float = 3.0
    production: bool = False
    serve_prototype: bool = True
    require_credentials: bool = False
    client_requests_per_minute: int = 60
    client_request_burst: int = 10
    global_requests_per_minute: int = 300
    global_request_burst: int = 40
    client_ip_header: str | None = None

    @property
    def is_configured(self) -> bool:
        return bool(self.client_id and self.client_secret)

    def validate_for_startup(self) -> None:
        has_client_id = bool(self.client_id)
        has_client_secret = bool(self.client_secret)
        if has_client_id != has_client_secret:
            raise ValueError(
                "TOSS_CLIENT_ID and TOSS_CLIENT_SECRET must be configured together"
            )
        if self.require_credentials and not self.is_configured:
            raise ValueError("Toss API credentials are required in production")
        if self.production:
            if self.host != "0.0.0.0":
                raise ValueError("production host must be 0.0.0.0")
            if self.serve_prototype:
                raise ValueError("prototype serving is disabled in production")
            if not self.require_credentials:
                raise ValueError("production credentials requirement cannot be disabled")

    @classmethod
    def from_env(cls) -> "Config":
        production = _boolean_from_env("MUMCHIT_PRODUCTION", False)
        if production:
            if os.getenv("MUMCHIT_PORT", "").strip():
                raise ValueError("MUMCHIT_PORT is local-only; production uses PORT")
            port_name = "PORT"
            port_default = 8080
        else:
            port_name = (
                "MUMCHIT_PORT"
                if os.getenv("MUMCHIT_PORT", "").strip()
                else "PORT"
            )
            port_default = 4173
        port_value = _integer_from_env(port_name, port_default, 1, 65535)
        strict_numbers = production
        requested_host = os.getenv("MUMCHIT_HOST", "").strip()
        if production and requested_host and requested_host != "0.0.0.0":
            raise ValueError("MUMCHIT_HOST must be 0.0.0.0 in production")
        serve_prototype = _boolean_from_env(
            "MUMCHIT_SERVE_PROTOTYPE", not production
        )
        require_credentials = _boolean_from_env(
            "MUMCHIT_REQUIRE_CREDENTIALS", production
        )
        client_ip_header = os.getenv("MUMCHIT_CLIENT_IP_HEADER", "").strip() or None
        if client_ip_header and not re.fullmatch(r"[A-Za-z0-9-]+", client_ip_header):
            raise ValueError("MUMCHIT_CLIENT_IP_HEADER must be an HTTP header name")
        return cls(
            client_id=os.getenv("TOSS_CLIENT_ID", "").strip(),
            client_secret=os.getenv("TOSS_CLIENT_SECRET", "").strip(),
            # 자격증명이 임의 호스트로 전송되지 않도록 운영 경로는 공식 HTTPS 주소로 고정한다.
            # 테스트는 Config를 직접 생성해 localhost fake server를 주입한다.
            api_base_url=DEFAULT_TOSS_API_BASE_URL,
            host="0.0.0.0"
            if production
            else (requested_host or "127.0.0.1"),
            port=port_value,
            upstream_timeout_seconds=_number_from_env(
                "MUMCHIT_UPSTREAM_TIMEOUT_SECONDS",
                8.0,
                1.0,
                30.0,
                strict=strict_numbers,
            ),
            market_cache_seconds=_number_from_env(
                "MUMCHIT_MARKET_CACHE_SECONDS",
                5.0,
                1.0,
                600.0,
                strict=strict_numbers,
            ),
            stale_cache_seconds=_number_from_env(
                "MUMCHIT_STALE_CACHE_SECONDS",
                300.0,
                0.0,
                3600.0,
                strict=strict_numbers,
            ),
            retry_backoff_seconds=_number_from_env(
                "MUMCHIT_RETRY_BACKOFF_SECONDS",
                3.0,
                1.0,
                30.0,
                strict=strict_numbers,
            ),
            production=production,
            serve_prototype=serve_prototype,
            require_credentials=require_credentials,
            client_requests_per_minute=_integer_from_env(
                "MUMCHIT_CLIENT_REQUESTS_PER_MINUTE", 60, 1, 600
            ),
            client_request_burst=_integer_from_env(
                "MUMCHIT_CLIENT_REQUEST_BURST", 10, 1, 100
            ),
            global_requests_per_minute=_integer_from_env(
                "MUMCHIT_GLOBAL_REQUESTS_PER_MINUTE", 300, 1, 3000
            ),
            global_request_burst=_integer_from_env(
                "MUMCHIT_GLOBAL_REQUEST_BURST", 40, 1, 500
            ),
            client_ip_header=client_ip_header,
        )


class TossProxyError(Exception):
    """클라이언트에 안전하게 전달할 수 있도록 정규화한 오류."""

    def __init__(
        self,
        code: str,
        message: str,
        *,
        http_status: int = 502,
        upstream_status: int | None = None,
        request_id: str | None = None,
        retry_after: str | None = None,
    ) -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.http_status = http_status
        self.upstream_status = upstream_status
        self.request_id = request_id
        self.retry_after = retry_after


class _RejectRedirectHandler(HTTPRedirectHandler):
    """Bearer 토큰이 다른 origin으로 전달될 가능성을 원천 차단한다."""

    def redirect_request(
        self,
        req: Request,
        fp: Any,
        code: int,
        msg: str,
        headers: Any,
        newurl: str,
    ) -> None:
        return None


@dataclass(frozen=True)
class _SectionCacheEntry:
    value: Any
    stored_at: float


class TossClient:
    """토큰을 메모리에만 보관하는 최소 토스증권 Open API 클라이언트."""

    def __init__(self, config: Config) -> None:
        self.config = config
        self._open = build_opener(_RejectRedirectHandler()).open
        self._access_token: str | None = None
        self._access_token_expires_at = 0.0
        self._token_lock = threading.Lock()
        self._section_cache: dict[str, _SectionCacheEntry] = {}
        self._section_retry_not_before: dict[str, float] = {}
        self._section_cache_lock = threading.Lock()
        self._stock_names: dict[str, tuple[str, float]] = {}
        self._stock_names_retry_not_before = 0.0

    def _decode_json(self, raw: bytes) -> dict[str, Any]:
        try:
            decoded = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise TossProxyError(
                "toss-invalid-response",
                "토스증권 API 응답을 읽지 못했습니다.",
            ) from exc
        if not isinstance(decoded, dict):
            raise TossProxyError(
                "toss-invalid-response",
                "토스증권 API 응답 형식이 올바르지 않습니다.",
            )
        return decoded

    def _request_json(
        self,
        method: str,
        path: str,
        *,
        query: dict[str, str] | None = None,
        form: dict[str, str] | None = None,
        access_token: str | None = None,
    ) -> dict[str, Any]:
        url = f"{self.config.api_base_url}{path}"
        if query:
            url = f"{url}?{urlencode(query)}"

        headers = {"Accept": "application/json"}
        data = None
        if form is not None:
            data = urlencode(form).encode("utf-8")
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        if access_token:
            headers["Authorization"] = f"Bearer {access_token}"

        request = Request(url, data=data, method=method, headers=headers)
        try:
            with self._open(
                request,
                timeout=self.config.upstream_timeout_seconds,
            ) as response:
                raw = response.read(MAX_UPSTREAM_BODY_BYTES + 1)
                if len(raw) > MAX_UPSTREAM_BODY_BYTES:
                    raise TossProxyError(
                        "toss-response-too-large",
                        "토스증권 API 응답 크기가 허용 범위를 넘었습니다.",
                    )
                return self._decode_json(raw)
        except HTTPError as exc:
            response_headers = exc.headers
            body = exc.read(65536)
            exc.close()
            error_code = "toss-upstream-error"
            request_id = _safe_identifier(
                response_headers.get("X-Request-Id"),
                fallback=None,
                max_length=128,
            )
            try:
                payload = json.loads(body.decode("utf-8"))
                if isinstance(payload, dict):
                    error = payload.get("error")
                    if isinstance(error, dict):
                        error_code = _safe_identifier(
                            error.get("code"),
                            fallback=error_code,
                            max_length=80,
                        ) or error_code
                        request_id = _safe_identifier(
                            error.get("requestId"),
                            fallback=request_id,
                            max_length=128,
                        )
                    elif isinstance(error, str):
                        error_code = _safe_identifier(
                            error,
                            fallback=error_code,
                            max_length=80,
                        ) or error_code
            except (UnicodeDecodeError, json.JSONDecodeError):
                pass

            public_status = 503 if exc.code == 429 else 502
            public_message = (
                "토스증권 API 요청이 너무 많습니다. 잠시 뒤 다시 시도해 주세요."
                if exc.code == 429
                else "토스증권 API가 요청을 처리하지 못했습니다."
            )
            raise TossProxyError(
                error_code,
                public_message,
                http_status=public_status,
                upstream_status=exc.code,
                request_id=request_id,
                retry_after=response_headers.get("Retry-After"),
            ) from exc
        except (URLError, TimeoutError, HTTPException) as exc:
            raise TossProxyError(
                "toss-unavailable",
                "토스증권 API에 연결할 수 없습니다.",
                http_status=502,
            ) from exc

    def _get_access_token(self) -> str:
        if not self.config.is_configured:
            raise TossProxyError(
                "toss-not-configured",
                "토스증권 API 환경변수가 설정되지 않았습니다.",
                http_status=503,
            )

        with self._token_lock:
            now = time.monotonic()
            if self._access_token and now < self._access_token_expires_at:
                return self._access_token

            payload = self._request_json(
                "POST",
                "/oauth2/token",
                form={
                    "grant_type": "client_credentials",
                    "client_id": self.config.client_id,
                    "client_secret": self.config.client_secret,
                },
            )
            token = payload.get("access_token")
            expires_in = payload.get("expires_in")
            if not isinstance(token, str) or not token:
                raise TossProxyError(
                    "toss-invalid-token-response",
                    "토스증권 인증 응답에 액세스 토큰이 없습니다.",
                )
            try:
                lifetime = max(float(expires_in), 1.0)
            except (TypeError, ValueError):
                lifetime = 300.0

            # 만료 직전 요청 실패를 피하되, 매우 짧은 테스트 토큰도 재사용한다.
            safety_margin = min(60.0, lifetime * 0.1)
            self._access_token = token
            self._access_token_expires_at = now + max(lifetime - safety_margin, 0.5)
            return token

    def _invalidate_access_token(self, token: str) -> None:
        with self._token_lock:
            if self._access_token == token:
                self._access_token = None
                self._access_token_expires_at = 0.0

    def _authorized_get(self, path: str, query: dict[str, str] | None = None) -> dict[str, Any]:
        token = self._get_access_token()
        try:
            return self._request_json("GET", path, query=query, access_token=token)
        except TossProxyError as exc:
            if exc.upstream_status != 401:
                raise

        # 다른 프로세스에서 같은 client의 토큰을 재발급했을 수 있어 1회만 갱신한다.
        self._invalidate_access_token(token)
        fresh_token = self._get_access_token()
        return self._request_json("GET", path, query=query, access_token=fresh_token)

    @staticmethod
    def _invalid_optional_response() -> TossProxyError:
        return TossProxyError(
            "toss-invalid-response",
            "토스증권 시장 데이터 응답 형식이 올바르지 않습니다.",
        )

    def _optional_value(
        self,
        cache_key: str,
        ttl: float,
        fetcher: Callable[[], Any],
    ) -> tuple[Any | None, bool]:
        now = time.monotonic()
        with self._section_cache_lock:
            cached = self._section_cache.get(cache_key)
            if cached is not None and now - cached.stored_at < ttl:
                return deepcopy(cached.value), False
            retry_at = self._section_retry_not_before.get(cache_key, 0.0)
            if now < retry_at:
                return None, True

        try:
            value = fetcher()
        except TossProxyError:
            with self._section_cache_lock:
                self._section_retry_not_before[cache_key] = (
                    time.monotonic() + OPTIONAL_FAILURE_RETRY_SECONDS
                )
            return None, True

        with self._section_cache_lock:
            self._section_cache[cache_key] = _SectionCacheEntry(
                value=deepcopy(value),
                stored_at=time.monotonic(),
            )
            self._section_retry_not_before.pop(cache_key, None)
        return value, False

    def _normalize_candles(self, payload: dict[str, Any]) -> dict[str, Any]:
        result = payload.get("result")
        candles = result.get("candles") if isinstance(result, dict) else None
        if not isinstance(candles, list) or not 2 <= len(candles) <= 200:
            raise self._invalid_optional_response()

        normalized: list[tuple[datetime, dict[str, str]]] = []
        seen_timestamps: set[str] = set()
        for candle in candles:
            if not isinstance(candle, dict):
                raise self._invalid_optional_response()
            timestamp = _valid_datetime_text(candle.get("timestamp"))
            open_price = _validated_decimal_text(
                candle.get("openPrice"), minimum=Decimal("0.0000000001")
            )
            high_price = _validated_decimal_text(
                candle.get("highPrice"), minimum=Decimal("0.0000000001")
            )
            low_price = _validated_decimal_text(
                candle.get("lowPrice"), minimum=Decimal("0.0000000001")
            )
            close_price = _validated_decimal_text(
                candle.get("closePrice"), minimum=Decimal("0.0000000001")
            )
            volume = _decimal_value(candle.get("volume"), minimum=Decimal(0))
            if (
                timestamp is None
                or timestamp in seen_timestamps
                or open_price is None
                or high_price is None
                or low_price is None
                or close_price is None
                or volume is None
            ):
                raise self._invalid_optional_response()

            open_value = Decimal(open_price)
            high_value = Decimal(high_price)
            low_value = Decimal(low_price)
            close_value = Decimal(close_price)
            if high_value < max(open_value, low_value, close_value) or low_value > min(
                open_value, high_value, close_value
            ):
                raise self._invalid_optional_response()

            seen_timestamps.add(timestamp)
            parsed_timestamp = datetime.fromisoformat(timestamp)
            normalized.append(
                (
                    parsed_timestamp,
                    {
                        "openPrice": open_price,
                        "highPrice": high_price,
                        "lowPrice": low_price,
                        "closePrice": close_price,
                    },
                )
            )

        normalized.sort(key=lambda item: item[0])
        latest = normalized[-1][1]
        with localcontext() as context:
            context.prec = 80
            # 최신 봉은 평균에서 제외. 각 일자의 전일 종가를 같은 분모로 사용.
            ranges = [
                (Decimal(normalized[i][1]["highPrice"]) - Decimal(normalized[i][1]["lowPrice"]))
                / Decimal(normalized[i - 1][1]["closePrice"])
                for i in range(max(1, len(normalized) - 21), len(normalized) - 1)
            ]
            range_context = {
                "date": normalized[-1][0].astimezone(SEOUL).date().isoformat(),
                "rangeRate": _decimal_text(
                    (Decimal(latest["highPrice"]) - Decimal(latest["lowPrice"]))
                    / Decimal(normalized[-2][1]["closePrice"]), places=8),
                "averageRangeRate": _decimal_text(sum(ranges) / len(ranges), places=8) if ranges else None,
                "sampleCount": len(ranges),
            }
        return {
            "openPrice": latest["openPrice"],
            "highPrice": latest["highPrice"],
            "lowPrice": latest["lowPrice"],
            "previousClose": normalized[-2][1]["closePrice"],
            "sparkline": [item[1]["closePrice"] for item in normalized[-20:]],
            "rangeContext": range_context,
        }

    def _fetch_benchmark_candles(self, symbol: str) -> dict[str, Any]:
        payload = self._authorized_get(
            f"/api/v1/market-indicators/{symbol}/candles",
            {"interval": "1d", "count": "22"},
        )
        return self._normalize_candles(payload)

    def _fetch_global_prices(self) -> dict[str, dict[str, Any]]:
        tickers = [spec["ticker"] for spec in GLOBAL_ASSET_SPECS.values()]
        payload = self._authorized_get(
            "/api/v1/prices",
            {"symbols": ",".join(tickers)},
        )
        result = payload.get("result")
        if not isinstance(result, list):
            raise self._invalid_optional_response()

        expected = set(tickers)
        normalized: dict[str, dict[str, Any]] = {}
        duplicates: set[str] = set()
        for row in result:
            if not isinstance(row, dict):
                continue
            ticker = row.get("symbol")
            if ticker not in expected:
                continue
            if ticker in normalized:
                duplicates.add(ticker)
                continue
            price = _validated_decimal_text(
                row.get("lastPrice"), minimum=Decimal("0.0000000001")
            )
            currency = row.get("currency")
            timestamp = row.get("timestamp")
            if price is None or currency != "USD":
                continue
            normalized[ticker] = {
                "lastPrice": price,
                "currency": currency,
                "timestamp": _valid_datetime_text(timestamp),
            }

        for ticker in duplicates:
            normalized.pop(ticker, None)
        if not normalized:
            raise self._invalid_optional_response()
        return normalized

    def _fetch_global_candles(self, ticker: str) -> dict[str, Any]:
        payload = self._authorized_get(
            "/api/v1/candles",
            {"symbol": ticker, "interval": "1d", "count": "20"},
        )
        return self._normalize_candles(payload)

    def _fetch_exchange_rate(self) -> dict[str, Any]:
        payload = self._authorized_get(
            "/api/v1/exchange-rate",
            {"baseCurrency": "USD", "quoteCurrency": "KRW"},
        )
        result = payload.get("result")
        if not isinstance(result, dict):
            raise self._invalid_optional_response()

        rate = _validated_decimal_text(
            result.get("rate"), minimum=Decimal("0.0000000001")
        )
        mid_rate = _validated_decimal_text(
            result.get("midRate"), minimum=Decimal("0.0000000001")
        )
        basis_point = _validated_decimal_text(result.get("basisPoint"))
        change_type = result.get("rateChangeType")
        valid_from = _valid_datetime_text(result.get("validFrom"))
        valid_until = _valid_datetime_text(result.get("validUntil"))
        if (
            result.get("baseCurrency") != "USD"
            or result.get("quoteCurrency") != "KRW"
            or rate is None
            or mid_rate is None
            or basis_point is None
            or change_type not in {"UP", "EQUAL", "DOWN"}
            or valid_from is None
            or valid_until is None
            or datetime.fromisoformat(valid_from) >= datetime.fromisoformat(valid_until)
        ):
            raise self._invalid_optional_response()

        return {
            "pair": "USD/KRW",
            "rate": rate,
            "midRate": mid_rate,
            "basisPoint": basis_point,
            "changeType": change_type,
            "validFrom": valid_from,
            "validUntil": valid_until,
            "available": True,
        }

    def _normalize_flow_amount(self, value: Any) -> dict[str, str]:
        if not isinstance(value, dict):
            raise self._invalid_optional_response()
        buy = _decimal_value(
            value.get("buyAmount"), minimum=Decimal(0), integer=True
        )
        sell = _decimal_value(
            value.get("sellAmount"), minimum=Decimal(0), integer=True
        )
        if buy is None or sell is None:
            raise self._invalid_optional_response()
        buy_text = str(value["buyAmount"]).strip()
        sell_text = str(value["sellAmount"]).strip()
        net_text = _decimal_text(buy - sell)
        if len(net_text) > 30:
            raise self._invalid_optional_response()
        return {
            "buyAmount": buy_text,
            "sellAmount": sell_text,
            "netAmount": net_text,
        }

    def _fetch_investor_flow(self, symbol: str) -> dict[str, Any]:
        payload = self._authorized_get(
            f"/api/v1/market-indicators/{symbol}/investor-trading",
            {"interval": "1d", "count": "1"},
        )
        result = payload.get("result")
        records = result.get("records") if isinstance(result, dict) else None
        if not isinstance(records, list) or len(records) != 1:
            raise self._invalid_optional_response()
        record = records[0]
        if not isinstance(record, dict):
            raise self._invalid_optional_response()
        date = _valid_date_text(record.get("date"))
        updated_at = _valid_datetime_text(record.get("updatedAt"))
        if date is None or updated_at is None:
            raise self._invalid_optional_response()

        return {
            "symbol": symbol,
            "name": BENCHMARK_NAMES[symbol],
            "date": date,
            "updatedAt": updated_at,
            "available": True,
            "individual": self._normalize_flow_amount(record.get("individual")),
            "foreigner": self._normalize_flow_amount(record.get("foreigner")),
            "institution": self._normalize_flow_amount(record.get("institution")),
        }

    def _fetch_ranking(
        self,
        ranking_type: str,
        duration: str,
        count: int,
    ) -> dict[str, Any]:
        payload = self._authorized_get(
            "/api/v1/rankings",
            {
                "type": ranking_type,
                "marketCountry": "KR",
                "duration": duration,
                "excludeInvestmentCaution": "true",
                "count": str(count),
            },
        )
        result = payload.get("result")
        rows = result.get("rankings") if isinstance(result, dict) else None
        if not isinstance(rows, list) or len(rows) > count:
            raise self._invalid_optional_response()
        ranked_at_raw = result.get("rankedAt")
        ranked_at = (
            None if ranked_at_raw is None else _valid_datetime_text(ranked_at_raw)
        )
        if ranked_at_raw is not None and ranked_at is None:
            raise self._invalid_optional_response()
        if rows and ranked_at is None:
            raise self._invalid_optional_response()

        normalized_rows: list[dict[str, Any]] = []
        seen_ranks: set[int] = set()
        seen_symbols: set[str] = set()
        for row in rows:
            if not isinstance(row, dict):
                raise self._invalid_optional_response()
            rank = row.get("rank")
            symbol = row.get("symbol")
            currency = row.get("currency")
            price = row.get("price")
            if (
                isinstance(rank, bool)
                or not isinstance(rank, int)
                or not 1 <= rank <= 100
                or rank in seen_ranks
                or not isinstance(symbol, str)
                or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9.\-]{0,31}", symbol)
                or symbol in seen_symbols
                or currency not in {"KRW", "USD"}
                or not isinstance(price, dict)
            ):
                raise self._invalid_optional_response()
            last_price = _validated_decimal_text(
                price.get("lastPrice"), minimum=Decimal("0.0000000001")
            )
            base_price = _validated_decimal_text(
                price.get("basePrice"), minimum=Decimal("0.0000000001")
            )
            change_rate_raw = price.get("changeRate")
            change_rate = (
                None
                if change_rate_raw is None
                else _validated_decimal_text(change_rate_raw)
            )
            trading_volume = _validated_decimal_text(
                row.get("tradingVolume"), minimum=Decimal(0), integer=True
            )
            trading_amount = _validated_decimal_text(
                row.get("tradingAmount"), minimum=Decimal(0), integer=True
            )
            if (
                last_price is None
                or base_price is None
                or (change_rate_raw is not None and change_rate is None)
                or trading_volume is None
                or trading_amount is None
            ):
                raise self._invalid_optional_response()
            seen_ranks.add(rank)
            seen_symbols.add(symbol)
            normalized_rows.append(
                {
                    "rank": rank,
                    "symbol": symbol,
                    "name": symbol,
                    "currency": currency,
                    "lastPrice": last_price,
                    "basePrice": base_price,
                    "changeRate": change_rate,
                    "tradingVolume": trading_volume,
                    "tradingAmount": trading_amount,
                }
            )

        normalized_rows.sort(key=lambda item: item["rank"])
        return {"rankedAt": ranked_at, "available": True, "rows": normalized_rows}

    def _stock_names_for_symbols(
        self,
        symbols: list[str],
    ) -> tuple[dict[str, str], bool]:
        if not symbols:
            return {}, False
        now = time.monotonic()
        with self._section_cache_lock:
            names: dict[str, str] = {}
            for symbol in symbols:
                cached = self._stock_names.get(symbol)
                if cached is not None and now - cached[1] < STOCK_NAME_CACHE_SECONDS:
                    names[symbol] = cached[0]
            missing = [symbol for symbol in symbols if symbol not in names]
            retry_blocked = now < self._stock_names_retry_not_before

        if missing and not retry_blocked:
            try:
                payload = self._authorized_get(
                    "/api/v1/stocks", {"symbols": ",".join(missing)}
                )
                result = payload.get("result")
                if not isinstance(result, list) or len(result) > len(missing):
                    raise self._invalid_optional_response()
                received: dict[str, str] = {}
                for row in result:
                    if not isinstance(row, dict):
                        raise self._invalid_optional_response()
                    symbol = row.get("symbol")
                    name = row.get("name")
                    if (
                        symbol not in missing
                        or symbol in received
                        or not isinstance(name, str)
                        or not name.strip()
                        or len(name.strip()) > 120
                    ):
                        raise self._invalid_optional_response()
                    received[symbol] = name.strip()
                with self._section_cache_lock:
                    stored_at = time.monotonic()
                    for symbol, name in received.items():
                        self._stock_names[symbol] = (name, stored_at)
                    self._stock_names_retry_not_before = 0.0
                names.update(received)
            except TossProxyError:
                with self._section_cache_lock:
                    self._stock_names_retry_not_before = (
                        time.monotonic() + OPTIONAL_FAILURE_RETRY_SECONDS
                    )

        return names, any(symbol not in names for symbol in symbols)

    @staticmethod
    def _unavailable_benchmark(symbol: str) -> dict[str, Any]:
        return {
            "symbol": symbol,
            "name": BENCHMARK_NAMES[symbol],
            "lastPrice": None,
            "timestamp": None,
            "available": False,
            "openPrice": None,
            "highPrice": None,
            "lowPrice": None,
            "previousClose": None,
            "change": None,
            "changeRate": None,
            "sparkline": [],
        }

    @staticmethod
    def _unavailable_exchange_rate() -> dict[str, Any]:
        return {
            "pair": "USD/KRW",
            "rate": None,
            "midRate": None,
            "basisPoint": None,
            "changeType": None,
            "validFrom": None,
            "validUntil": None,
            "available": False,
        }

    @staticmethod
    def _unavailable_global_asset(key: str) -> dict[str, Any]:
        if key == "USD_KRW":
            return {
                "key": key,
                "name": "달러/원",
                "instrumentSymbol": "USD/KRW",
                "instrumentName": "USD/KRW · 1분 참고 환율",
                "representation": "reference_rate",
                "lastPrice": None,
                "previousClose": None,
                "change": None,
                "changeRate": None,
                "currency": "KRW",
                "timestamp": None,
                "available": False,
                "source": "toss-securities-open-api",
                "sparkline": [],
            }
        spec = GLOBAL_ASSET_SPECS[key]
        return {
            "key": key,
            "name": spec["name"],
            "instrumentSymbol": spec["ticker"],
            "instrumentName": spec["instrumentName"],
            "representation": spec["representation"],
            "lastPrice": None,
            "previousClose": None,
            "change": None,
            "changeRate": None,
            "currency": "USD",
            "timestamp": None,
            "available": False,
            "source": "toss-securities-open-api",
            "sparkline": [],
        }

    @staticmethod
    def _unavailable_investor_flow(symbol: str) -> dict[str, Any]:
        unavailable_amount = {
            "buyAmount": None,
            "sellAmount": None,
            "netAmount": None,
        }
        return {
            "symbol": symbol,
            "name": BENCHMARK_NAMES[symbol],
            "date": None,
            "updatedAt": None,
            "available": False,
            "individual": dict(unavailable_amount),
            "foreigner": dict(unavailable_amount),
            "institution": dict(unavailable_amount),
        }

    @staticmethod
    def _unavailable_ranking() -> dict[str, Any]:
        return {"rankedAt": None, "available": False, "rows": []}

    def fetch_market_monitor(self) -> dict[str, Any]:
        # Fail authentication once, before fanning out, so invalid credentials do
        # not trigger one token request per optional section.
        self._get_access_token()

        jobs: dict[str, Callable[[], Any]] = {
            "us-session": lambda: self._optional_value(
                "us-session", 300,
                lambda: self._authorized_get("/api/v1/market-calendar/US")),
            "bond-yields": lambda: self._optional_value(
                "bond-yields", 60,
                lambda: self._authorized_get("/api/v1/market-indicators/prices",
                    {"symbols": "KR_BOND_3Y,KR_BOND_10Y"})),
            "core.calendar": lambda: self._authorized_get(
                "/api/v1/market-calendar/KR"
            ),
            "core.indicators": lambda: self._authorized_get(
                "/api/v1/market-indicators/prices",
                {"symbols": ",".join(MARKET_INDICATOR_NAMES)},
            ),
            "benchmarks.kospi": lambda: self._optional_value(
                "benchmark.KOSPI",
                OPTIONAL_SECTION_TTLS["benchmark"],
                lambda: self._fetch_benchmark_candles("KOSPI"),
            ),
            "benchmarks.kosdaq": lambda: self._optional_value(
                "benchmark.KOSDAQ",
                OPTIONAL_SECTION_TTLS["benchmark"],
                lambda: self._fetch_benchmark_candles("KOSDAQ"),
            ),
            "exchange-rate": lambda: self._optional_value(
                "exchange-rate",
                OPTIONAL_SECTION_TTLS["exchange-rate"],
                self._fetch_exchange_rate,
            ),
            "global.prices": lambda: self._optional_value(
                "global-prices",
                OPTIONAL_SECTION_TTLS["global-price"],
                self._fetch_global_prices,
            ),
            "investor-flows.kospi": lambda: self._optional_value(
                "investor-flow.KOSPI",
                OPTIONAL_SECTION_TTLS["investor-flow"],
                lambda: self._fetch_investor_flow("KOSPI"),
            ),
            "investor-flows.kosdaq": lambda: self._optional_value(
                "investor-flow.KOSDAQ",
                OPTIONAL_SECTION_TTLS["investor-flow"],
                lambda: self._fetch_investor_flow("KOSDAQ"),
            ),
        }
        for public_name, (ranking_type, duration, count) in RANKING_SPECS.items():
            jobs[f"rankings.{public_name}"] = partial(
                self._optional_value,
                f"ranking.{public_name}",
                OPTIONAL_SECTION_TTLS["ranking"],
                partial(self._fetch_ranking, ranking_type, duration, count),
            )
        for key, spec in GLOBAL_ASSET_SPECS.items():
            jobs[f"global.charts.{key}"] = partial(
                self._optional_value,
                f"global-chart.{spec['ticker']}",
                OPTIONAL_SECTION_TTLS["global-chart"],
                partial(self._fetch_global_candles, spec["ticker"]),
            )

        results: dict[str, Any] = {}
        failed_optional: set[str] = set()
        with ThreadPoolExecutor(max_workers=len(jobs)) as executor:
            futures = {executor.submit(fetcher): name for name, fetcher in jobs.items()}
            for future in as_completed(futures):
                name = futures[future]
                try:
                    result = future.result()
                except TossProxyError:
                    if name.startswith("core."):
                        raise
                    failed_optional.add(name)
                    continue
                except Exception:
                    if name.startswith("core."):
                        raise
                    LOGGER.warning(
                        json.dumps(
                            {
                                "event": "optional_market_section_failed",
                                "section": name,
                            },
                            separators=(",", ":"),
                        )
                    )
                    failed_optional.add(name)
                    continue

                if name.startswith("core."):
                    results[name] = result
                else:
                    value, failed = result
                    if failed:
                        failed_optional.add(name)
                    else:
                        results[name] = value

        calendar_payload = results["core.calendar"]
        indicators_payload = results["core.indicators"]

        calendar = calendar_payload.get("result")
        indicator_rows = indicators_payload.get("result")
        if not isinstance(calendar, dict) or not isinstance(indicator_rows, list):
            raise TossProxyError(
                "toss-invalid-response",
                "토스증권 시장 데이터 응답 형식이 올바르지 않습니다.",
            )

        rows_by_symbol: dict[str, dict[str, Any]] = {}
        duplicate_symbols: set[str] = set()
        for row in indicator_rows:
            if not isinstance(row, dict):
                continue
            symbol = str(row.get("symbol") or "")
            if symbol in MARKET_INDICATOR_NAMES:
                if symbol in rows_by_symbol:
                    duplicate_symbols.add(symbol)
                rows_by_symbol[symbol] = row

        indices: list[dict[str, Any]] = []
        available_count = 0
        for symbol, name in MARKET_INDICATOR_NAMES.items():
            row = {} if symbol in duplicate_symbols else rows_by_symbol.get(symbol, {})
            raw_price = row.get("lastPrice")
            available = _is_valid_index_price(raw_price)
            timestamp = row.get("timestamp")
            if not available or not isinstance(timestamp, str):
                timestamp = None
            if available:
                available_count += 1
            indices.append(
                {
                    "symbol": symbol,
                    "name": name,
                    "lastPrice": raw_price.strip() if available else None,
                    "timestamp": timestamp,
                    "available": available,
                }
            )

        indices_by_symbol = {row["symbol"]: row for row in indices}
        benchmarks: list[dict[str, Any]] = []
        for symbol, result_key in (
            ("KOSPI", "benchmarks.kospi"),
            ("KOSDAQ", "benchmarks.kosdaq"),
        ):
            candle = results.get(result_key)
            index = indices_by_symbol[symbol]
            if candle is None or not index["available"]:
                benchmarks.append(self._unavailable_benchmark(symbol))
                if result_key not in failed_optional:
                    failed_optional.add(result_key)
                continue
            last_value = _decimal_value(
                index["lastPrice"], minimum=Decimal("0.0000000001")
            )
            previous_value = _decimal_value(
                candle["previousClose"], minimum=Decimal("0.0000000001")
            )
            if last_value is None or previous_value is None:
                benchmarks.append(self._unavailable_benchmark(symbol))
                failed_optional.add(result_key)
                continue
            with localcontext() as context:
                context.prec = 80
                difference = last_value - previous_value
                change = _decimal_text(difference)
                change_rate = _decimal_text(
                    difference / previous_value,
                    places=6,
                )
            if len(change) > 30 or len(change_rate) > 30:
                benchmarks.append(self._unavailable_benchmark(symbol))
                failed_optional.add(result_key)
                continue
            benchmarks.append(
                {
                    "symbol": symbol,
                    "name": BENCHMARK_NAMES[symbol],
                    "lastPrice": index["lastPrice"],
                    "timestamp": index["timestamp"],
                    "available": True,
                    "openPrice": candle["openPrice"],
                    "highPrice": candle["highPrice"],
                    "lowPrice": candle["lowPrice"],
                    "previousClose": candle["previousClose"],
                    "change": change,
                    "changeRate": change_rate,
                    "sparkline": candle["sparkline"],
                    "rangeContext": candle.get("rangeContext"),
                }
            )

        exchange_rate = results.get("exchange-rate")
        if exchange_rate is None:
            exchange_rate = self._unavailable_exchange_rate()

        global_assets: list[dict[str, Any]] = []
        if exchange_rate["available"]:
            global_assets.append(
                {
                    "key": "USD_KRW",
                    "name": "달러/원",
                    "instrumentSymbol": "USD/KRW",
                    "instrumentName": "USD/KRW · 1분 참고 환율",
                    "representation": "reference_rate",
                    "lastPrice": exchange_rate["rate"],
                    "previousClose": None,
                    "change": None,
                    "changeRate": None,
                    "currency": "KRW",
                    "timestamp": exchange_rate["validFrom"],
                    "available": True,
                    "source": "toss-securities-open-api",
                    "sparkline": [],
                }
            )
        else:
            global_assets.append(self._unavailable_global_asset("USD_KRW"))

        global_prices = results.get("global.prices") or {}
        for key, spec in GLOBAL_ASSET_SPECS.items():
            current = global_prices.get(spec["ticker"])
            if current is None:
                global_assets.append(self._unavailable_global_asset(key))
                failed_optional.add("global.prices")
                continue

            candle = results.get(f"global.charts.{key}")
            previous_close = candle.get("previousClose") if candle else None
            previous_value = _decimal_value(
                previous_close, minimum=Decimal("0.0000000001")
            )
            last_value = _decimal_value(
                current["lastPrice"], minimum=Decimal("0.0000000001")
            )
            change: str | None = None
            change_rate: str | None = None
            if previous_value is not None and last_value is not None:
                with localcontext() as context:
                    context.prec = 80
                    difference = last_value - previous_value
                    candidate_change = _decimal_text(difference)
                    candidate_rate = _decimal_text(
                        difference / previous_value,
                        places=6,
                    )
                if len(candidate_change) <= 30 and len(candidate_rate) <= 30:
                    change = candidate_change
                    change_rate = candidate_rate

            global_assets.append(
                {
                    "key": key,
                    "name": spec["name"],
                    "instrumentSymbol": spec["ticker"],
                    "instrumentName": spec["instrumentName"],
                    "representation": spec["representation"],
                    "lastPrice": current["lastPrice"],
                    "previousClose": previous_close,
                    "change": change,
                    "changeRate": change_rate,
                    "currency": current["currency"],
                    "timestamp": current["timestamp"],
                    "available": True,
                    "source": "toss-securities-open-api",
                    "sparkline": candle.get("sparkline", []) if candle else [],
                }
            )

        investor_flows: list[dict[str, Any]] = []
        for symbol, result_key in (
            ("KOSPI", "investor-flows.kospi"),
            ("KOSDAQ", "investor-flows.kosdaq"),
        ):
            investor_flows.append(
                results.get(result_key) or self._unavailable_investor_flow(symbol)
            )

        rankings: dict[str, dict[str, Any]] = {}
        for public_name in RANKING_SPECS:
            result_key = f"rankings.{public_name}"
            rankings[public_name] = (
                results.get(result_key) or self._unavailable_ranking()
            )

        ranked_symbols = list(
            dict.fromkeys(
                row["symbol"]
                for section in rankings.values()
                for row in section["rows"]
            )
        )
        names, missing_names = self._stock_names_for_symbols(ranked_symbols)
        if missing_names:
            failed_optional.add("rankings.names")
        for section in rankings.values():
            for row in section["rows"]:
                row["name"] = names.get(row["symbol"], row["symbol"])

        warning_order = [
            "benchmarks.kospi",
            "benchmarks.kosdaq",
            "exchange-rate",
            "global.prices",
            *[f"global.charts.{key}" for key in GLOBAL_ASSET_SPECS],
            "investor-flows.kospi",
            "investor-flows.kosdaq",
            "rankings.tradingAmount",
            "rankings.gainers",
            "rankings.losers",
            "rankings.names",
            "us-session",
            "bond-yields",
        ]
        warnings = [code for code in warning_order if code in failed_optional]

        now = datetime.now(SEOUL)
        fetched_at = now.isoformat(timespec="seconds")
        return {
            "ok": True,
            "source": "toss-securities-open-api",
            "fetchedAt": fetched_at,
            "asOf": fetched_at,
            "market": summarize_market(calendar, now),
            "calendar": calendar,
            "indices": indices,
            "benchmarks": benchmarks,
            "exchangeRate": exchange_rate,
            "globalAssets": global_assets,
            "investorFlows": investor_flows,
            "rankings": rankings,
            "economicCalendar": economic_calendar(now),
            "usSession": summarize_us_session(results.get("us-session"), now),
            "bondYields": normalize_bond_yields(results.get("bond-yields")),
            "warnings": warnings,
            "partial": (
                available_count != len(MARKET_INDICATOR_NAMES) or bool(warnings)
            ),
            "stale": False,
        }


def economic_calendar(now: datetime) -> dict[str, Any]:
    try:
        data = json.loads(Path(__file__).with_name("market_events.json").read_text())
        events = []
        for event in data["events"]:
            scheduled = datetime.fromisoformat(event["localDateTime"]).replace(
                tzinfo=ZoneInfo(event["timeZone"]))
            if scheduled > now:
                events.append({
                    key: event[key] for key in ("id", "title", "sourceName", "sourceURL")
                } | {"scheduledAt": scheduled.astimezone(SEOUL).isoformat()})
        return {
            "available": True, "verifiedAt": data["verifiedAt"],
            "coverageThrough": data["coverageThrough"],
            "events": sorted(events, key=lambda event: event["scheduledAt"])[:3],
        }
    except (OSError, ValueError, KeyError, TypeError):
        return {"available": False, "events": []}


def normalize_bond_yields(payload: Any) -> list[dict[str, Any]]:
    rows = payload.get("result") if isinstance(payload, dict) else None
    output = []
    for symbol, name in (("KR_BOND_3Y", "국고채 3년"), ("KR_BOND_10Y", "국고채 10년")):
        matches = [r for r in rows if isinstance(r, dict) and r.get("symbol") == symbol] if isinstance(rows, list) else []
        row = matches[0] if len(matches) == 1 else {}
        value = _validated_decimal_text(row.get("lastPrice"), minimum=Decimal("-100"))
        if value is not None and Decimal(value) > 100:
            value = None
        output.append({"symbol": symbol, "name": name, "yieldPercent": value,
            "timestamp": _valid_datetime_text(row.get("timestamp")), "available": value is not None})
    return output


def summarize_us_session(payload: Any, now: datetime) -> dict[str, Any]:
    calendar = payload.get("result") if isinstance(payload, dict) else None
    if not isinstance(calendar, dict) or not isinstance(calendar.get("today"), dict):
        return {"available": False, "statusLabel": "미국 장 정보 확인 불가"}
    # 미국 현지 날짜와 한국 날짜가 다르고, 애프터장은 다음 한국 날짜까지 이어진다.
    slots = []
    for day_key in ("previousBusinessDay", "today", "nextBusinessDay"):
        day = calendar.get(day_key)
        if not isinstance(day, dict):
            continue
        for key, label in (("dayMarket", "데이마켓"), ("preMarket", "프리마켓"),
                           ("regularMarket", "정규장"), ("afterMarket", "애프터마켓")):
            session = day.get(key)
            if not isinstance(session, dict):
                continue
            start, end = _parse_datetime(session.get("startTime")), _parse_datetime(session.get("endTime"))
            if start and end and start < end:
                slots.append((start, end, label))
    for start, end, label in sorted(slots):
        if start <= now < end:
            return {"available": True, "statusLabel": label + " 운영 중", "nextTransitionAt": end.isoformat()}
    upcoming = sorted(slot for slot in slots if slot[0] > now)
    return {"available": True, "statusLabel": "장외 시간" if upcoming else "휴장 / 운영시간 없음",
        "nextTransitionAt": upcoming[0][0].isoformat() if upcoming else None}


def _parse_datetime(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        parsed = datetime.fromisoformat(value)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=SEOUL)
    return parsed.astimezone(SEOUL)


def _first_session_start(day: Any) -> str | None:
    if not isinstance(day, dict):
        return None
    integrated = day.get("integrated")
    if not isinstance(integrated, dict):
        return None
    for key in ("preMarket", "regularMarket", "afterMarket"):
        session = integrated.get(key)
        if isinstance(session, dict) and isinstance(session.get("startTime"), str):
            return session["startTime"]
    return None


def summarize_market(calendar: dict[str, Any], now: datetime) -> dict[str, Any]:
    """KRX+NXT 통합 세션 응답을 전광판용 현재 상태로 정규화한다."""

    now = now.astimezone(SEOUL)
    today = calendar.get("today")
    next_business_day = calendar.get("nextBusinessDay")
    if not isinstance(today, dict):
        raise TossProxyError(
            "toss-invalid-calendar",
            "국내 장 운영시간 응답 형식이 올바르지 않습니다.",
        )

    day = str(today.get("date") or now.date().isoformat())
    integrated = today.get("integrated")
    next_business_start = _first_session_start(next_business_day)
    if not isinstance(integrated, dict):
        return {
            "date": day,
            "status": "closed",
            "statusLabel": "오늘은 휴장입니다",
            "isTrading": False,
            "session": None,
            "sessionStart": None,
            "sessionEnd": None,
            "nextTransitionAt": next_business_start,
        }

    session_specs = (
        ("preMarket", "pre_market", "프리마켓 운영 중"),
        ("regularMarket", "regular_market", "정규장 운영 중"),
        ("afterMarket", "after_market", "애프터마켓 운영 중"),
    )
    sessions: list[dict[str, Any]] = []
    for source_key, status, label in session_specs:
        raw = integrated.get(source_key)
        if not isinstance(raw, dict):
            continue
        start = _parse_datetime(raw.get("startTime"))
        end = _parse_datetime(raw.get("endTime"))
        if start and end:
            sessions.append(
                {
                    "sourceKey": source_key,
                    "status": status,
                    "label": label,
                    "start": start,
                    "end": end,
                    "startRaw": raw.get("startTime"),
                    "endRaw": raw.get("endTime"),
                }
            )

    sessions.sort(key=lambda item: item["start"])
    for session in sessions:
        if session["start"] <= now < session["end"]:
            return {
                "date": day,
                "status": session["status"],
                "statusLabel": session["label"],
                "isTrading": True,
                "session": session["sourceKey"],
                "sessionStart": session["startRaw"],
                "sessionEnd": session["endRaw"],
                "nextTransitionAt": session["endRaw"],
            }

    future_sessions = [session for session in sessions if session["start"] > now]
    if future_sessions:
        upcoming = future_sessions[0]
        first = sessions[0] if sessions else upcoming
        before_open = now < first["start"]
        return {
            "date": day,
            "status": "before_open" if before_open else "session_break",
            "statusLabel": "장 시작 전" if before_open else "장 전환 중",
            "isTrading": False,
            "session": None,
            "sessionStart": None,
            "sessionEnd": None,
            "nextTransitionAt": upcoming["startRaw"],
        }

    return {
        "date": day,
        "status": "closed",
        "statusLabel": "오늘 장이 끝났습니다",
        "isTrading": False,
        "session": None,
        "sessionStart": None,
        "sessionEnd": None,
        "nextTransitionAt": next_business_start,
    }


def _retry_delay_seconds(retry_after: str | None, default: float) -> float:
    delay = default
    if retry_after:
        normalized = retry_after.strip()
        try:
            if normalized.isdigit():
                delay = float(int(normalized))
            else:
                retry_at = parsedate_to_datetime(normalized)
                if retry_at.tzinfo is None:
                    retry_at = retry_at.replace(tzinfo=timezone.utc)
                delay = retry_at.timestamp() - time.time()
        except (AttributeError, TypeError, ValueError, OverflowError):
            delay = default
    if not math.isfinite(delay):
        delay = default
    return max(delay, 1.0)


def _retry_delay_for_error(error: TossProxyError, default: float) -> float:
    delay = _retry_delay_seconds(error.retry_after, default)
    if error.upstream_status in {401, 403}:
        # Credential and allow-list failures do not recover on a five-second poll.
        # Keep a longer server-side negative cache so repeated client polling does
        # not repeatedly request an OAuth token (and trigger provider alerts).
        return max(delay, AUTH_FAILURE_RETRY_SECONDS)
    return delay


def _copy_proxy_error(error: TossProxyError, retry_after_seconds: float) -> TossProxyError:
    return TossProxyError(
        error.code,
        error.message,
        http_status=error.http_status,
        upstream_status=error.upstream_status,
        request_id=error.request_id,
        retry_after=str(max(1, math.ceil(retry_after_seconds))),
    )


def _calendar_for_current_day(calendar: dict[str, Any], now: datetime) -> dict[str, Any]:
    """자정 경계의 짧은 stale 구간에도 캐시된 다음 영업일 정보를 활용한다."""

    current_date = now.astimezone(SEOUL).date().isoformat()
    today = calendar.get("today")
    next_business_day = calendar.get("nextBusinessDay")
    today_date = today.get("date") if isinstance(today, dict) else None
    next_date = next_business_day.get("date") if isinstance(next_business_day, dict) else None

    if today_date == current_date:
        return calendar
    if next_date == current_date and isinstance(next_business_day, dict):
        return {
            "today": next_business_day,
            "previousBusinessDay": today,
            "nextBusinessDay": {},
        }
    if (
        isinstance(today_date, str)
        and isinstance(next_date, str)
        and today_date < current_date < next_date
    ):
        return {
            "today": {"date": current_date, "integrated": None},
            "previousBusinessDay": today,
            "nextBusinessDay": next_business_day,
        }
    return calendar


class AppState:
    def __init__(self, config: Config) -> None:
        self.config = config
        self.client = TossClient(config)
        self._cache_lock = threading.Lock()
        self._cache_condition = threading.Condition(self._cache_lock)
        self._fetch_in_progress = False
        self._cached_payload: dict[str, Any] | None = None
        self._cached_at = 0.0
        self._retry_not_before = 0.0
        self._last_error: TossProxyError | None = None

    def _present_cached(
        self,
        payload: dict[str, Any],
        *,
        stale: bool,
        age: float,
        retry_after_seconds: float | None = None,
    ) -> dict[str, Any]:
        presented = dict(payload)
        calendar = presented.get("calendar")
        now = datetime.now(SEOUL)
        if isinstance(calendar, dict):
            presented["market"] = summarize_market(
                _calendar_for_current_day(calendar, now),
                now,
            )
        presented["stale"] = stale
        if stale:
            presented["staleAgeSeconds"] = round(max(age, 0.0), 1)
            presented["warning"] = "새 데이터를 불러오지 못해 마지막 값을 표시합니다."
            if retry_after_seconds is not None:
                presented["retryAfterSeconds"] = max(1, math.ceil(retry_after_seconds))
        else:
            presented.pop("staleAgeSeconds", None)
            presented.pop("warning", None)
            presented.pop("retryAfterSeconds", None)
        return presented

    def market_monitor(self) -> dict[str, Any]:
        while True:
            with self._cache_condition:
                request_started_at = time.monotonic()
                age = (
                    request_started_at - self._cached_at
                    if self._cached_payload is not None
                    else math.inf
                )
                if (
                    self._cached_payload is not None
                    and age < self.config.market_cache_seconds
                ):
                    return self._present_cached(
                        self._cached_payload,
                        stale=False,
                        age=age,
                    )

                if (
                    request_started_at < self._retry_not_before
                    and self._last_error is not None
                ):
                    retry_in = self._retry_not_before - request_started_at
                    if (
                        self._cached_payload is not None
                        and age <= self.config.stale_cache_seconds
                    ):
                        return self._present_cached(
                            self._cached_payload,
                            stale=True,
                            age=age,
                            retry_after_seconds=retry_in,
                        )
                    raise _copy_proxy_error(self._last_error, retry_in)

                if self._fetch_in_progress:
                    # The condition releases the lock while another request does
                    # network I/O, then re-checks cache and backoff state.
                    self._cache_condition.wait(
                        timeout=self.config.upstream_timeout_seconds + 1
                    )
                    continue

                self._fetch_in_progress = True
                break

        try:
            payload = self.client.fetch_market_monitor()
        except TossProxyError as exc:
            with self._cache_condition:
                failed_at = time.monotonic()
                failed_age = (
                    failed_at - self._cached_at
                    if self._cached_payload is not None
                    else math.inf
                )
                retry_delay = _retry_delay_for_error(
                    exc,
                    self.config.retry_backoff_seconds,
                )
                self._retry_not_before = failed_at + retry_delay
                self._last_error = _copy_proxy_error(exc, retry_delay)
                self._fetch_in_progress = False
                self._cache_condition.notify_all()
                if (
                    self._cached_payload is None
                    or failed_age > self.config.stale_cache_seconds
                ):
                    raise self._last_error
                return self._present_cached(
                    self._cached_payload,
                    stale=True,
                    age=failed_age,
                    retry_after_seconds=retry_delay,
                )
        except Exception:
            with self._cache_condition:
                self._fetch_in_progress = False
                self._cache_condition.notify_all()
            raise

        with self._cache_condition:
            self._cached_payload = payload
            self._cached_at = time.monotonic()
            self._retry_not_before = 0.0
            self._last_error = None
            self._fetch_in_progress = False
            self._cache_condition.notify_all()
            return self._present_cached(payload, stale=False, age=0.0)


@dataclass
class _ClientBucket:
    tokens: float
    updated_at: float


class ClientRateLimiter:
    """프로세스 단위 방어선. 배포 ingress 제한과 함께 사용한다."""

    def __init__(self, requests_per_minute: int, burst: int) -> None:
        self.refill_per_second = requests_per_minute / 60.0
        self.capacity = float(burst)
        self._buckets: OrderedDict[str, _ClientBucket] = OrderedDict()
        self._lock = threading.Lock()
        self._max_clients = 4096

    def check(self, client_key: str) -> tuple[bool, int | None]:
        now = time.monotonic()
        with self._lock:
            bucket = self._buckets.get(client_key)
            if bucket is None:
                if len(self._buckets) >= self._max_clients:
                    self._buckets.popitem(last=False)
                bucket = _ClientBucket(tokens=self.capacity, updated_at=now)
                self._buckets[client_key] = bucket
            else:
                self._buckets.move_to_end(client_key)

            elapsed = max(now - bucket.updated_at, 0.0)
            bucket.tokens = min(
                self.capacity,
                bucket.tokens + elapsed * self.refill_per_second,
            )
            bucket.updated_at = now
            if bucket.tokens >= 1:
                bucket.tokens -= 1
                return True, None

            retry_after = max(
                1,
                math.ceil((1 - bucket.tokens) / self.refill_per_second),
            )
            return False, retry_after


class MumchitWSGIApplication:
    """운영 컨테이너용 API-only WSGI 애플리케이션."""

    def __init__(self, config: Config, app_state: AppState | None = None) -> None:
        config.validate_for_startup()
        self.config = config
        self.app_state = app_state or AppState(config)
        self.rate_limiter = ClientRateLimiter(
            config.client_requests_per_minute,
            config.client_request_burst,
        )
        self.global_rate_limiter = ClientRateLimiter(
            config.global_requests_per_minute,
            config.global_request_burst,
        )

    def __call__(
        self,
        environ: dict[str, Any],
        start_response: Callable[[str, list[tuple[str, str]]], Any],
    ) -> Iterable[bytes]:
        started_at = time.monotonic()
        method = str(environ.get("REQUEST_METHOD") or "").upper()
        path = str(environ.get("PATH_INFO") or "")
        query = str(environ.get("QUERY_STRING") or "")
        request_id = secrets.token_hex(8)
        status = 404
        retry_after: str | None = None
        error_code: str | None = None

        if method != "GET":
            status = 405
            payload: dict[str, Any] = {
                "ok": False,
                "error": {"code": "method-not-allowed", "message": "GET만 지원합니다."},
            }
            error_code = "method-not-allowed"
        elif query:
            payload = {
                "ok": False,
                "error": {"code": "not-found", "message": "API 경로를 찾을 수 없습니다."},
            }
            error_code = "not-found"
        elif path == "/healthz":
            status = 200
            payload = {"ok": True, "service": "mumchit-market-proxy"}
        elif path == "/readyz":
            ready = self.app_state.config.is_configured
            status = 200 if ready else 503
            payload = {
                "ok": ready,
                "service": "mumchit-market-proxy",
                "ready": ready,
            }
            error_code = None if ready else "not-ready"
        elif path == "/api/market-monitor":
            allowed, retry_seconds = self.rate_limiter.check(self._client_key(environ))
            if not allowed:
                status = 429
                retry_after = str(retry_seconds or 1)
                error_code = "rate-limit-exceeded"
                payload = {
                    "ok": False,
                    "error": {
                        "code": error_code,
                        "message": "요청이 너무 많습니다. 잠시 뒤 다시 시도해 주세요.",
                    },
                }
            else:
                globally_allowed, global_retry_seconds = self.global_rate_limiter.check(
                    "global"
                )
                if not globally_allowed:
                    status = 429
                    retry_after = str(global_retry_seconds or 1)
                    error_code = "global-rate-limit-exceeded"
                    payload = {
                        "ok": False,
                        "error": {
                            "code": error_code,
                            "message": "서비스 요청이 많습니다. 잠시 뒤 다시 시도해 주세요.",
                        },
                    }
                else:
                    status, payload, retry_after, error_code = self._market_response(
                        request_id
                    )
        else:
            payload = {
                "ok": False,
                "error": {"code": "not-found", "message": "API 경로를 찾을 수 없습니다."},
            }
            error_code = "not-found"

        body = json.dumps(
            payload,
            ensure_ascii=False,
            separators=(",", ":"),
        ).encode("utf-8")
        headers = [
            ("Content-Type", "application/json; charset=utf-8"),
            ("Content-Length", str(len(body))),
            ("Cache-Control", "no-store"),
            ("X-Content-Type-Options", "nosniff"),
            ("Referrer-Policy", "no-referrer"),
            ("X-Request-ID", request_id),
        ]
        if status == 405:
            headers.append(("Allow", "GET"))
        if retry_after:
            headers.append(("Retry-After", retry_after))
        start_response(f"{status} {HTTPStatus(status).phrase}", headers)
        self._log_request(method, path, status, started_at, error_code, request_id)
        return [body]

    def _client_key(self, environ: dict[str, Any]) -> str:
        if self.config.client_ip_header:
            header_key = "HTTP_" + self.config.client_ip_header.upper().replace("-", "_")
            forwarded_value = str(environ.get(header_key) or "")
            if forwarded_value:
                normalized = self._normalize_ip(forwarded_value.split(",", 1)[0])
                if normalized:
                    return normalized
        return self._normalize_ip(str(environ.get("REMOTE_ADDR") or "")) or "unknown"

    @staticmethod
    def _normalize_ip(value: str) -> str | None:
        try:
            return str(ipaddress.ip_address(value.strip()))
        except ValueError:
            return None

    def _market_response(
        self,
        request_id: str,
    ) -> tuple[int, dict[str, Any], str | None, str | None]:
        try:
            return 200, self.app_state.market_monitor(), None, None
        except TossProxyError as exc:
            error: dict[str, Any] = {
                "code": exc.code,
                "message": exc.message,
            }
            if exc.request_id:
                error["requestId"] = exc.request_id
            return exc.http_status, {"ok": False, "error": error}, exc.retry_after, exc.code
        except Exception as exc:
            LOGGER.error(
                json.dumps(
                    {
                        "event": "unexpected_error",
                        "requestId": request_id,
                        "exceptionType": type(exc).__name__,
                    },
                    separators=(",", ":"),
                )
            )
            return (
                500,
                {
                    "ok": False,
                    "error": {
                        "code": "internal-error",
                        "message": "시장 데이터를 처리하지 못했습니다.",
                    },
                },
                None,
                "internal-error",
            )

    @staticmethod
    def _log_request(
        method: str,
        path: str,
        status: int,
        started_at: float,
        error_code: str | None,
        request_id: str,
    ) -> None:
        event: dict[str, Any] = {
            "event": "http_request",
            "method": method,
            "path": path,
            "status": status,
            "durationMs": round((time.monotonic() - started_at) * 1000, 1),
            "requestId": request_id,
        }
        if error_code:
            event["errorCode"] = error_code
        LOGGER.info(json.dumps(event, separators=(",", ":")))


def create_wsgi_app() -> MumchitWSGIApplication:
    config = Config.from_env()
    if not config.production:
        raise ValueError("Gunicorn entry point requires MUMCHIT_PRODUCTION=1")
    return MumchitWSGIApplication(config)


class MarketProxyHandler(SimpleHTTPRequestHandler):
    server_version = "MumchitMarketProxy/1.0"
    sys_version = ""

    def __init__(
        self,
        *args: Any,
        app_state: AppState,
        directory: str,
        serve_prototype: bool,
        **kwargs: Any,
    ) -> None:
        self.app_state = app_state
        self.serve_prototype = serve_prototype
        super().__init__(*args, directory=directory, **kwargs)

    def end_headers(self) -> None:
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        super().end_headers()

    def _send_json(
        self,
        status: int,
        payload: dict[str, Any],
        *,
        retry_after: str | None = None,
    ) -> None:
        body = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if retry_after:
            self.send_header("Retry-After", retry_after)
        self.end_headers()
        self.wfile.write(body)

    def _resolve_static_target(self, request_path: str) -> Path | None:
        try:
            decoded_path = unquote(request_path, errors="strict")
        except UnicodeDecodeError:
            return None
        if "\x00" in decoded_path or "\\" in decoded_path or decoded_path.startswith("//"):
            return None

        if decoded_path == "/":
            relative_path = "prototype-v2.html"
        elif decoded_path.startswith("/prototype/"):
            relative_path = decoded_path.removeprefix("/prototype/")
        elif decoded_path.startswith("/"):
            relative_path = decoded_path.removeprefix("/")
        else:
            return None

        segments = relative_path.split("/")
        if not segments or any(
            not segment or segment in {".", ".."} or segment.startswith(".")
            for segment in segments
        ):
            return None

        static_root = Path(self.directory).resolve()
        candidate = static_root
        try:
            for segment in segments:
                candidate /= segment
                if candidate.is_symlink():
                    return None
            target = candidate.resolve(strict=True)
            target.relative_to(static_root)
        except (OSError, RuntimeError, ValueError):
            return None
        if not target.is_file():
            return None
        return target

    def _serve_static(self, *, head_only: bool) -> None:
        parsed = urlsplit(self.path)
        target = self._resolve_static_target(parsed.path)
        if target is None:
            self.send_error(404, "Not Found")
            return

        try:
            source = target.open("rb")
        except OSError:
            self.send_error(404, "Not Found")
            return
        try:
            file_stat = os.fstat(source.fileno())
            if not stat.S_ISREG(file_stat.st_mode):
                self.send_error(404, "Not Found")
                return
            self.send_response(200)
            self.send_header("Content-Type", self.guess_type(str(target)))
            self.send_header("Content-Length", str(file_stat.st_size))
            self.send_header("Last-Modified", self.date_time_string(file_stat.st_mtime))
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            if not head_only:
                shutil.copyfileobj(source, self.wfile)
        finally:
            source.close()

    def _send_api_not_found(self) -> None:
        self._send_json(
            404,
            {
                "ok": False,
                "error": {"code": "not-found", "message": "API 경로를 찾을 수 없습니다."},
            },
        )

    def _send_health(self, *, readiness: bool) -> None:
        configured = self.app_state.config.is_configured
        ready = configured if readiness else True
        payload: dict[str, Any] = {
            "ok": ready,
            "service": "mumchit-market-proxy",
        }
        if readiness:
            payload["ready"] = ready
        self._send_json(200 if ready else 503, payload)

    def _send_head_not_allowed(self) -> None:
        self.send_response(405)
        self.send_header("Allow", "GET")
        self.send_header("Content-Length", "0")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()

    def do_GET(self) -> None:
        parsed = urlsplit(self.path)
        if parsed.path == "/healthz":
            self._send_health(readiness=False)
            return
        if parsed.path == "/readyz":
            self._send_health(readiness=True)
            return
        if parsed.path == "/api/market-monitor":
            try:
                self._send_json(200, self.app_state.market_monitor())
            except TossProxyError as exc:
                error: dict[str, Any] = {
                    "code": exc.code,
                    "message": exc.message,
                }
                if exc.request_id:
                    error["requestId"] = exc.request_id
                self.log_error("market monitor failed: %s", exc.code)
                self._send_json(
                    exc.http_status,
                    {"ok": False, "error": error},
                    retry_after=exc.retry_after,
                )
            except Exception:
                # 예외 문자열에는 환경 정보가 섞일 수 있어 로그와 응답에 노출하지 않는다.
                self.log_error("market monitor failed: unexpected-error")
                self._send_json(
                    500,
                    {
                        "ok": False,
                        "error": {
                            "code": "internal-error",
                            "message": "시장 데이터를 처리하지 못했습니다.",
                        },
                    },
                )
            return

        if parsed.path.startswith("/api/"):
            self._send_api_not_found()
            return

        if not self.serve_prototype:
            self._send_api_not_found()
            return
        self._serve_static(head_only=False)

    def do_HEAD(self) -> None:
        parsed = urlsplit(self.path)
        if parsed.path.startswith("/api/") or parsed.path in {"/healthz", "/readyz"}:
            self._send_head_not_allowed()
            return
        if not self.serve_prototype:
            self._send_head_not_allowed()
            return
        self._serve_static(head_only=True)


class MumchitHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True


def create_server(
    config: Config | None = None,
    *,
    static_directory: Path | None = None,
) -> ThreadingHTTPServer:
    resolved_config = config or Config.from_env()
    resolved_config.validate_for_startup()
    if resolved_config.production:
        raise ValueError("production mode must use the Gunicorn WSGI entry point")
    root = (static_directory or Path(__file__).resolve().parent / "prototype").resolve()
    if resolved_config.serve_prototype and not root.is_dir():
        raise ValueError(f"프로토타입 디렉토리를 찾을 수 없습니다: {root}")
    handler = partial(
        MarketProxyHandler,
        app_state=AppState(resolved_config),
        directory=str(root),
        serve_prototype=resolved_config.serve_prototype,
    )
    return MumchitHTTPServer((resolved_config.host, resolved_config.port), handler)


def main() -> None:
    config = Config.from_env()
    config.validate_for_startup()
    server = create_server(config)
    host, port = server.server_address[:2]
    mode = "운영 API" if config.production else "로컬 개발 서버"
    print(f"멈칫멈칫 {mode}: http://{host}:{port}/", flush=True)
    if not config.is_configured:
        print("시장 데이터 비활성: TOSS_CLIENT_ID와 TOSS_CLIENT_SECRET을 설정해 주세요.")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
