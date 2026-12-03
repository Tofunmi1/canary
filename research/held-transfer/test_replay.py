import unittest
from unittest.mock import patch

from fetch import DAYS, daily_blocks
from replay import Book, MAX_TICK, MIN_TICK, Q, Segment, calibrate, ceil_div, evaluate, fee_share, price_tick, tick_price


class ReplayTest(unittest.TestCase):
    def test_daily_cutoff_is_strict_even_with_repeated_timestamps(self):
        times = [0, 2, 3, 3, 3, 4, 7, 7, 10]

        def rpc(method, params):
            self.assertEqual(method, "eth_getBlockByNumber")
            n = len(times) - 1 if params[0] == "finalized" else int(params[0], 16)
            return {"number": hex(n), "timestamp": hex(times[n]), "hash": hex(n)}

        rpc.batch = lambda calls, size: [rpc(*p) for p in calls]
        with patch("fetch.BOUNDARIES", [3, 7, 10]):
            self.assertEqual([row[0] for row in daily_blocks(rpc)], [1, 5, 7])

    def test_canonical_prices_and_tick_round_trip(self):
        self.assertEqual(tick_price(MIN_TICK), 4295128739)
        self.assertEqual(tick_price(0), Q)
        self.assertEqual(tick_price(MAX_TICK), 1461446703485210103287273052203988822378723970342)
        for t in (-100, -15, -1, 0, 1, 15, 100):
            self.assertEqual(price_tick(tick_price(t)), t)
            self.assertEqual(price_tick(tick_price(t) - 1), t - 1)

    def test_up_across_initialized_ticks_net_of_protocol_fee(self):
        start, goal = tick_price(-1), tick_price(1)
        l = 10**12
        book = Book([start, -1, l, 25 << 12, 100, 0, 0], [(0, 2 * l, 2 * l), (1, 2 * l, -2 * l)], (-256, 511))
        n1 = ceil_div(l * (Q - start), Q)
        n2 = ceil_div(3 * l * (goal - Q), Q)
        f1, f2 = [ceil_div(n * 125, 1_000_000 - 125) for n in (n1, n2)]
        amount = n1 + n2 + f1 + f2
        steps, gross, expected = book.swap(1, -amount, goal, l, 1, 125)
        self.assertEqual(gross, expected)
        self.assertEqual([s.liquidity for s in steps], [l, 3 * l])
        self.assertEqual([s.fee for s in steps], [f1 - (n1 + f1) * 25 // 1_000_000,
                                                 f2 - (n2 + f2) * 25 // 1_000_000])

    def test_down_from_exact_tick_crosses_before_earning_fee(self):
        l = 10**12
        goal = tick_price(-1)
        book = Book([Q, 0, 3 * l, 0, 100, 0, 0], [(0, 2 * l, 2 * l)], (-256, 511))
        net = ceil_div(l * (Q - goal), goal)
        fee = ceil_div(net * 100, 999900)
        steps, gross, expected = book.swap(-(net + fee), 1, goal, l, -1, 100)
        self.assertEqual(gross, expected)
        self.assertEqual(steps, [Segment(0, Q, goal, -1, l, fee)])

    def test_fee_split_clips_path_and_dilutes_own_liquidity(self):
        # Token1 input uses a linear price-root path. Token0 uses 1/sqrt(price).
        up = Segment(1, Q, 3 * Q, 0, 9, 1000)
        down = Segment(0, 3 * Q, Q, 0, 9, 1000)
        self.assertAlmostEqual(fee_share(up, Q, 2 * Q, 1), 0.00005)
        self.assertAlmostEqual(fee_share(down, Q, 2 * Q, 1), 0.000075)
        self.assertEqual(fee_share(up, 4 * Q, 5 * Q, 1), 0.0)

    def test_donation_does_not_count_as_swap_fee_and_closing_state_is_checked(self):
        data = dict(opening=[Q, 0, 8, 0, 100, 0, 0], closing=[Q, 0, 8, 0, 100, 1 << 128, 0],
                    ticks=[], blocks=[[0, 0, ""], [1, 1, ""]], events=[[1, 0, "donate", 8, 0]])
        _, days, counts = calibrate(data)
        self.assertEqual(days, [[]])
        self.assertEqual(counts["fee_growth_replayed_over_chain"], [1.0, 1.0])
        data["closing"][2] += 1
        with self.assertRaisesRegex(ValueError, "closing state mismatch"):
            calibrate(data)

    def test_verdict_charges_both_ends_and_requires_actual_fee_income(self):
        prices = [(Q, 0)] * (DAYS + 1)
        marks = [(1.0, 1.0)] * (DAYS + 1)
        quiet = evaluate(prices, [[]] * DAYS, marks)
        self.assertFalse(quiet["passed"])
        self.assertAlmostEqual(quiet["final_usd"]["band"], 99970.0015)
        self.assertEqual(quiet["final_usd"]["hold"], 100_000.0)
        busy = evaluate(prices, [[Segment(1, Q, Q, 0, 10**12, 20_000_000)]] * DAYS, marks)
        self.assertTrue(busy["passed"])


if __name__ == "__main__":
    unittest.main()
