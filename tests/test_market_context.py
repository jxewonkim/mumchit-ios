import unittest
from datetime import datetime, timedelta
from decimal import Decimal
from unittest.mock import patch

import server


class MarketContextTests(unittest.TestCase):
    def test_twenty_day_average_excludes_current_and_uses_each_previous_close(self):
        client = server.TossClient(server.Config(client_id="test", client_secret="test"))
        start = datetime(2026, 8, 1, 9, tzinfo=server.SEOUL)
        rows = [{"timestamp": (start + timedelta(days=i)).isoformat(),
                 "openPrice": "100", "highPrice": "101" if i < 21 else "150",
                 "lowPrice": "99", "closePrice": "100", "volume": "0"}
                for i in range(22)]
        result = client._normalize_candles({"result": {"candles": rows[::-1]}})
        self.assertEqual(result["rangeContext"]["sampleCount"], 20)
        self.assertEqual(Decimal(result["rangeContext"]["averageRangeRate"]), Decimal("0.02"))
        self.assertEqual(Decimal(result["rangeContext"]["rangeRate"]), Decimal("0.51"))
        self.assertEqual(len(result["sparkline"]), 20)
        rows[-1]["highPrice"] = "98"
        with self.assertRaises(server.TossProxyError):
            client._normalize_candles({"result": {"candles": rows}})

    def test_short_history_does_not_claim_twenty_samples(self):
        client = server.TossClient(server.Config(client_id="test", client_secret="test"))
        rows = [{"timestamp": f"2026-09-0{i}T09:00:00+09:00", "openPrice": "100",
                 "highPrice": "100", "lowPrice": "100", "closePrice": "100", "volume": "0"}
                for i in (1, 2)]
        context = client._normalize_candles({"result": {"candles": rows}})["rangeContext"]
        self.assertEqual(context["sampleCount"], 0)
        self.assertIsNone(context["averageRangeRate"])
        self.assertEqual(Decimal(context["rangeRate"]), 0)

    def test_calendar_uses_dst_filters_elapsed_and_never_invents_future_events(self):
        september = server.economic_calendar(datetime(2026, 9, 7, tzinfo=server.SEOUL))
        self.assertEqual(september["events"][0]["scheduledAt"], "2026-09-11T21:30:00+09:00")
        self.assertEqual(september["events"][1]["scheduledAt"], "2026-09-17T03:00:00+09:00")
        november = server.economic_calendar(datetime(2026, 11, 1, tzinfo=server.SEOUL))
        self.assertEqual(november["events"][0]["scheduledAt"], "2026-11-10T22:30:00+09:00")
        self.assertEqual(november["events"][1]["scheduledAt"], "2026-12-10T04:00:00+09:00")
        self.assertEqual(server.economic_calendar(datetime(2027, 1, 1, tzinfo=server.SEOUL))["events"], [])
        with patch("pathlib.Path.read_text", side_effect=OSError):
            self.assertFalse(server.economic_calendar(datetime.now(server.SEOUL))["available"])

    def test_us_overnight_session_and_exact_end(self):
        payload = {"result": {"today": {}, "previousBusinessDay": {"regularMarket": {
            "startTime": "2026-09-04T22:30:00+09:00", "endTime": "2026-09-05T05:00:00+09:00"}}}}
        active = server.summarize_us_session(payload, datetime(2026, 9, 5, 4, tzinfo=server.SEOUL))
        self.assertEqual(active["statusLabel"], "정규장 운영 중")
        ended = server.summarize_us_session(payload, datetime(2026, 9, 5, 5, tzinfo=server.SEOUL))
        self.assertNotIn("운영 중", ended["statusLabel"])
        self.assertFalse(server.summarize_us_session(None, datetime.now(server.SEOUL))["available"])

    def test_bond_percent_units_negative_zero_and_duplicate_unavailable(self):
        rows = [{"symbol": "KR_BOND_3Y", "lastPrice": "0"},
                {"symbol": "KR_BOND_10Y", "lastPrice": "-0.2"}]
        bonds = server.normalize_bond_yields({"result": rows})
        self.assertEqual([b["yieldPercent"] for b in bonds], ["0", "-0.2"])
        rows.append(rows[0])
        self.assertFalse(server.normalize_bond_yields({"result": rows})[0]["available"])
        self.assertFalse(server.normalize_bond_yields(None)[1]["available"])
