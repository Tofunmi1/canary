#!/usr/bin/env python3
"""Score the one candidate from PLAN.md, only after the pool trace reconciles."""

import argparse
from bisect import bisect_left, bisect_right, insort
from collections import Counter
from dataclasses import dataclass
from functools import lru_cache
import gzip
from hashlib import sha256
import json
import math
from pathlib import Path
from statistics import fmean

from fetch import BOUNDARIES, DAYS, POOL

CAPITAL = 100_000.0
PIPS = 1_000_000
MICRO = 1_000_000  # both pool tokens have six decimals
Q = 1 << 96
MIN_TICK, MAX_TICK = -887272, 887272
# v4-core TickMath.sol (MIT): per-bit Q128.128 factors, so tick crossings match on-chain rounding.
TICK_FACTORS = (
    0xfffcb933bd6fad37aa2d162d1a594001, 0xfff97272373d413259a46990580e213a,
    0xfff2e50f5f656932ef12357cf3c7fdcc, 0xffe5caca7e10e4e61c3624eaa0941cd0,
    0xffcb9843d60f6159c9db58835c926644, 0xff973b41fa98c081472e6896dfb254c0,
    0xff2ea16466c96a3843ec78b326b52861, 0xfe5dee046a99a2a811c461f1969c3053,
    0xfcbe86c7900a88aedcffc83b479aa3a4, 0xf987a7253ac413176f2b074cf7815e54,
    0xf3392b0822b70005940c7a398e4b70f3, 0xe7159475a2c29b7443b29c7fa6e889d9,
    0xd097f3bdfd2022b8845ad8f792aa5825, 0xa9f746462d870fdf8a65dc1f90e061e5,
    0x70d869a156d2a1b890bb3df62baf32f7, 0x31be135f97d08fd981231505542fcfa6,
    0x9aa508b5b7a84e1c677de54f3e99bc9, 0x5d6af8dedb81196699c329225ee604,
    0x2216e584f5fa1ea926041bedfe98, 0x48a170391f7dc42444e8fa2,
)


def need(ok, note):
    if not ok:
        raise ValueError(note)


def ceil_div(n, d):
    return (n + d - 1) // d


@lru_cache(maxsize=4096)
def tick_price(tick):
    ratio = 1 << 128
    for i, factor in enumerate(TICK_FACTORS):
        if abs(tick) & (1 << i):
            ratio = ratio * factor >> 128
    if tick > 0:
        ratio = ((1 << 256) - 1) // ratio
    return ceil_div(ratio, 1 << 32)


def price_tick(q):
    guess = math.floor(2 * math.log(q / Q) / math.log1p(0.0001))
    while tick_price(guess) > q:
        guess -= 1
    while guess < MAX_TICK and tick_price(guess + 1) <= q:
        guess += 1
    return guess


@dataclass(frozen=True)
class Segment:
    currency: int
    q0: int
    q1: int
    tick: int
    liquidity: int
    fee: int


class Book:
    def __init__(self, opening, ticks, limits):
        self.q, self.tick, self.liq, self.protocol, self.lp, *self.growth = opening
        self.limits = limits
        self.info = {t: (gross, net) for t, gross, net in ticks}
        self.initialized = sorted(self.info)

    def modify(self, lo, hi, delta):
        if lo <= self.tick < hi:
            self.liq += delta
            need(self.liq >= 0, "negative active liquidity after a modify")
        if not delta:
            return
        for t, sign in ((lo, 1), (hi, -1)):
            if not self.limits[0] <= t <= self.limits[1]:
                continue  # outside the opening bitmap snapshot and all possible swap steps
            gross, net = self.info.get(t, (0, 0))
            new_gross, new_net = gross + delta, net + sign * delta
            need(new_gross >= abs(new_net), f"invalid gross/net liquidity at {t}")
            if new_gross == 0:
                self.initialized.pop(bisect_left(self.initialized, t))
                del self.info[t]
            else:
                if gross == 0:
                    insort(self.initialized, t)
                self.info[t] = (new_gross, new_net)

    def next_tick(self, down):
        i = bisect_right(self.initialized, self.tick)
        if down:
            edge = max(MIN_TICK, (self.tick // 256) * 256)
            return max(edge, self.initialized[i - 1]) if i else edge
        edge = min(MAX_TICK, ((self.tick + 1) // 256) * 256 + 255)
        return min(edge, self.initialized[i]) if i < len(self.initialized) else edge

    def add_growth(self, currency, fee, liquidity):
        if liquidity:
            self.growth[currency] += (fee << 128) // liquidity

    def swap(self, a0, a1, target, expected_liq, expected_tick, fee_pips):
        need(not (a0 < 0 and a1 < 0) and a0 * a1 <= 0, "unexpected swap amount signs")
        # Swap carries the caller's delta in v4: negative is input. A zero-amount
        # jump can also cross an empty price interval, so check price direction too.
        down = a0 < 0 or a1 >= 0 and (target < self.q or target == self.q and a1 > 0)
        need((target <= self.q if down else target >= self.q), "input and price directions disagree")
        currency = 0 if down else 1
        gross = -(a0 if down else a1)
        need(gross >= 0, "negative gross input")
        protocol = (self.protocol & 0xfff) if down else (self.protocol >> 12)
        need(fee_pips == self.lp + protocol - self.lp * protocol // PIPS, "swap fee disagrees with slot0")

        steps = []
        at_boundary = False
        while self.q != target or self.tick != expected_tick:
            edge = self.next_tick(down)
            endpoint = tick_price(edge)
            stop = max(target, endpoint) if down else min(target, endpoint)
            before = self.q, self.tick
            lo, hi = sorted((self.q, stop))
            amount = (ceil_div(self.liq * Q * (hi - lo), hi * lo) if down
                      else ceil_div(self.liq * (hi - lo), Q))
            fee = ceil_div(amount * fee_pips, PIPS - fee_pips)
            steps.append((self.q, stop, self.tick, self.liq, amount, fee))
            self.q = stop
            at_boundary = stop == endpoint
            if at_boundary:
                self.tick = edge - 1 if down else edge
                self.liq += (-1 if down else 1) * self.info.get(edge, (0, 0))[1]
            else:
                self.tick = price_tick(stop)
            need(before != (self.q, self.tick) and self.liq >= 0, "invalid tick traversal")
            if self.q == target:
                # A logged boundary tick must be the one obtained by actually crossing it.
                break
        need((self.tick, self.liq) == (expected_tick, expected_liq), "post-swap tick/liquidity mismatch")
        expected_gross = sum(s[4] + s[5] for s in steps)
        difference = gross - expected_gross
        if not steps or (at_boundary and difference > 0):
            # Fee-only dust input, possibly after an initialized tick crossing.
            steps.append((self.q, self.q, self.tick, self.liq, 0, difference))
        else:
            # If exact input ran out between ticks, the remaining input becomes the
            # last step's fee. Gross input is observed, not inferred from the rate.
            *final, fee = steps[-1]
            steps[-1] = (*final, fee + difference)

        segments = []
        for q0, q1, tick, liquidity, amount, fee in steps:
            need(fee >= 0, "gross input smaller than reconstructed net input")
            owed = (amount + fee) * protocol // PIPS
            need(owed <= fee, "invalid protocol fee")
            lp_fee = fee - owed
            self.add_growth(currency, lp_fee, liquidity)
            if liquidity and lp_fee:
                segments.append(Segment(currency, q0, q1, tick, liquidity, lp_fee))
        return segments, gross, expected_gross


def calibrate(data):
    opening, closing = data["opening"], data["closing"]
    events, blocks = data["events"], data["blocks"]
    visited = [opening[1], closing[1]] + [e[7] for e in events if e[2] == "swap"]
    limits = ((min(visited) // 256 - 1) * 256, (max(visited) // 256 + 2) * 256 - 1)
    book = Book(opening, data["ticks"], limits)
    next_event = 0
    totals = Counter()
    days, prices = [], [(book.q, book.tick)]
    for block, _, _ in blocks[1:]:
        segments = []
        while next_event < len(events) and events[next_event][0] <= block:
            b, i, kind, *fields = events[next_event]
            next_event += 1
            totals[kind] += 1
            try:
                if kind == "liquidity":
                    book.modify(*fields)
                elif kind == "protocol":
                    book.protocol, = fields
                elif kind == "donate":
                    for c, fee in enumerate(fields):
                        book.add_growth(c, fee, book.liq)
                elif kind == "swap":
                    steps, gross, expected = book.swap(*fields)
                    segments.extend(steps)
                    error = abs(gross - expected)
                    totals["gross_input"] += gross
                    totals["gross_error"] += error
                    totals["swap_matches"] += (error <= max(3, gross * 0.01))
                else:
                    raise ValueError(f"unknown event {kind}")
            except ValueError as err:
                raise ValueError(f"block {b}, log {i}: {err}") from err
        days.append(segments)
        prices.append((book.q, book.tick))
    need(next_event == len(events), "unprocessed events")
    need([book.q, book.tick, book.liq, book.protocol, book.lp] == closing[:5], "closing state mismatch")
    if totals["swap"]:
        need(totals["swap_matches"] >= 0.99 * totals["swap"], "fewer than 99% of swaps reconcile")
        need(totals["gross_error"] <= 0.001 * totals["gross_input"], "gross input error exceeds 0.1%")
    # Independent completeness diagnostic: compare fee growth per unit to the chain.
    delta = [(end - start) % (1 << 256) for start, end in zip(opening[5:], closing[5:])]
    replayed = [(end - start) % (1 << 256) for start, end in zip(opening[5:], book.growth)]
    ratios = [n / d if d else (1.0 if n == 0 else None) for n, d in zip(replayed, delta)]
    return prices, days, dict(totals, fee_growth_replayed_over_chain=ratios)


def inventory(q, lo, hi, liquidity):
    clamped = min(max(q, lo), hi)
    return (liquidity * Q * (hi - clamped) / (hi * clamped * MICRO),
            liquidity * (clamped - lo) / (Q * MICRO))


def marked(tokens, mark):
    return tokens[0] * mark[0] + tokens[1] * mark[1]


def fee_share(s, lo, hi, liquidity):
    if s.q0 == s.q1:
        fraction = float(lo <= s.q0 < hi)
        # Core uses the active tick, not rounded spot, when exactly on a boundary.
        if s.q0 in (lo, hi):
            fraction = float(lo <= tick_price(s.tick) < hi)
    else:
        a, b = sorted((s.q0, s.q1))
        x, y = max(a, lo), min(b, hi)
        if x >= y:
            return 0.0
        fraction = (y - x) / (b - a)
        if s.currency == 0:
            fraction *= (a * b) / (x * y)  # token0 input is proportional to delta 1/sqrt(price)
    return s.fee * fraction * (liquidity / (s.liquidity + liquidity)) / MICRO


def cost(notional):
    return 5.0 + 0.0001 * notional


def position(prices, days, marks, lo_tick, hi_tick):
    lo, hi = tick_price(lo_tick), tick_price(hi_tick)
    q = prices[0][0]
    prefund = CAPITAL - cost(CAPITAL)
    l = int(prefund / marked(inventory(q, lo, hi, 1), marks[0]))
    start_mix = inventory(q, lo, hi, l)
    idle = prefund - marked(start_mix, marks[0])
    fees = [0.0, 0.0]
    f = [0.0]
    principal = [CAPITAL]  # entry cost is included in day-one return
    total_lp_fees, captured = 0.0, 0.0
    for (q, _), segments, mark in zip(prices[1:], days, marks[1:]):
        for s in segments:
            take = fee_share(s, lo, hi, l)
            fees[s.currency] += take
            captured += take * mark[s.currency]
            total_lp_fees += s.fee * mark[s.currency] / MICRO
        principal.append(marked(inventory(q, lo, hi, l), mark) + idle)
        f.append(marked(fees, mark))

    def nav(multiplier):
        v = [p + multiplier * fee for p, fee in zip(principal, f)]
        v[-1] -= cost(v[-1])
        return v

    basket = [marked(start_mix, mark) * CAPITAL / marked(start_mix, marks[0]) for mark in marks]
    shocked = [(0.95 * marks[0][0], marks[0][1]), (marks[0][0], 0.95 * marks[0][1])]
    stress = [100 * ((marked(inventory(int(Q * math.sqrt(m[0] / m[1])), lo, hi, l), m) + idle)
                     / prefund - 1) for m in shocked]
    return nav(1.0), nav(0.5), basket, dict(fees_usd=f[-1], pool_swap_lp_fees_usd=total_lp_fees,
                                           pct_of_pool_swap_lp_fees=100 * captured / total_lp_fees if total_lp_fees else 0,
                                           stress_5pct_pct=stress, initial_tokens=start_mix,
                                           out_of_range_closes=sum(not lo_tick <= t < hi_tick for _, t in prices[1:]))


def nw_t(a, b, lag=7):
    d = [x1 / x0 - y1 / y0 for x0, x1, y0, y1 in zip(a, a[1:], b, b[1:])]
    mean, n = fmean(d), len(d)
    demeaned = [x - mean for x in d]
    variance = fmean(x * x for x in demeaned)
    for i in range(1, lag + 1):
        variance += 2 * (1 - i / (lag + 1)) * sum(x * y for x, y in zip(demeaned, demeaned[i:])) / n
    return mean / math.sqrt(variance / n) if variance > 0.0 else None


def rates(nav):
    def annual(a, b):
        return (nav[b] / nav[a] - 1) * 36_500 / (b - a)

    return [annual(0, DAYS), annual(0, DAYS // 2), annual(DAYS // 2, DAYS)]


def evaluate(prices, days, marks):
    center = prices[0][1]
    band, haircut, hold, details = position(prices, days, marks, center - 15, center + 15)
    full, _, _, full_details = position(prices, days, marks, MIN_TICK, MAX_TICK)
    r = dict(band=rates(band), full_range=rates(full), hold=rates(hold))
    comparisons = {}
    for name, other in (("full_range", full), ("hold", hold)):
        excess = [a - b for a, b in zip(r["band"], r[name])]
        t = nw_t(band, other)
        conservative = rates(haircut)[0] - r[name][0]
        passed = excess[0] >= 0.25 and min(excess[1:]) > 0.0 and t is not None and t >= 2 and conservative > 0.0
        comparisons[name] = dict(excess_pp_per_year=excess, newey_west_t=t, half_fee_excess_pp_per_year=conservative,
                                 passed=passed)
    return dict(returns_pct_per_year=r, final_usd=dict(band=band[-1], full_range=full[-1], hold=hold[-1]),
                band=details, full_range=full_details, comparisons=comparisons,
                passed=r["band"][0] > 0.0 and all(c["passed"] for c in comparisons.values()))


def pool_diagnostics(data):
    q, tick = data["opening"][:2]
    center = tick
    low_q = high_q = q
    first_block, last_block = data["blocks"][0][0] + 1, data["blocks"][-1][0]
    t, out = first_block, 0
    for b, _, kind, *fields in data["events"]:
        if kind != "swap":
            continue
        if not center - 15 <= tick < center + 15:
            out += b - t
        t, q, tick = b, fields[2], fields[4]
        low_q, high_q = min(low_q, q), max(high_q, q)
    if not center - 15 <= tick < center + 15:
        out += last_block + 1 - t
    return {"pool_usdt0_per_usdc_swap_extrema": [(q / Q) ** 2 for q in (low_q, high_q)],
            "pct_of_blocks_out_of_band": 100 * out / (last_block + 1 - first_block)}


def load(scratch, name, chain):
    data_bytes = gzip.decompress((scratch / f"{name}.json.gz").read_bytes())
    d = json.loads(data_bytes)
    need(d["chain"] == chain and d["boundaries"] == BOUNDARIES, f"wrong network or time window: {name}")
    need(len(d["blocks"]) == len(d["marks"]) == len(BOUNDARIES), f"missing daily marks: {name}")
    marks = [[raw / (10**dec) for raw, dec, _ in day] for day in d["marks"]]
    for target, (_, ts, _), day in zip(BOUNDARIES, d["blocks"], d["marks"]):
        need(0 < target - ts <= 600 and len(day) == 2, f"invalid boundary: {name}")
        need(all(raw > 0 and 0 <= ts - update <= 172_800 for raw, _, update in day), f"invalid mark: {name}")
    return d, marks, sha256(data_bytes).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scratch", type=Path)
    parser.add_argument("--calibrate-only", action="store_true", help="check the trace without looking at any returns")
    args = parser.parse_args()
    try:
        arb, a_mark, a_hash = load(args.scratch, "arbitrum", 42161)
        need(arb["pool_id"] == POOL, "wrong pool")
        prices, days, checks = calibrate(arb)
        if args.calibrate_only:
            print(json.dumps(checks, indent=2))
            return
        eth, e_mark, e_hash = load(args.scratch, "ethereum", 1)
        results = {"ethereum_marks": evaluate(prices, days, e_mark), "arbitrum_marks": evaluate(prices, days, a_mark)}
        report = dict(passed=all(r["passed"] for r in results.values()), pool_id=POOL, band_center_tick=prices[0][1],
                      records={"arbitrum": [arb["blocks"][0], arb["blocks"][-1], a_hash],
                               "ethereum": [eth["blocks"][0], eth["blocks"][-1], e_hash]},
                      calibration=checks, pool=pool_diagnostics(arb), results=results)
        print(json.dumps(report, indent=2, allow_nan=False))
    except (FileNotFoundError, ValueError) as err:
        parser.exit(1, f"NO VERDICT: {err}\n")


if __name__ == "__main__":
    main()
