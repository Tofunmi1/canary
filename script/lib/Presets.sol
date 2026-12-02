// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Config} from "../../src/lib/Types.sol";

// per pool class defaults. everything about size is a share of a book now, so nothing here depends on how big the
// pool is. pokeGate (~10x a poke's gas, in token1) and minBond are amounts, they depend on the pair
library Presets {
    enum PoolClass { Volatile30, VolatileLow, Stable }

    uint256 internal constant SQ_UP = 1095445115010332226; // sqrt(1.2), the 20% gap
    uint256 internal constant SQ_DN = 894427190999915879;

    function build(PoolClass k, uint256 minBond, uint256 pokeGate) internal pure returns (Config memory c) {
        c = Config({
            w0: 1e16, // 1% of its book
            mCap: 50e18,
            b: 5e15,
            stressShare: 5e14, // 0.05% of the book lost in the gap
            sqUp: SQ_UP,
            sqDn: SQ_DN,
            maxAge: 2 hours,
            tau: 2e16,
            freezeAfter: 1 hours,
            minBond: minBond,
            leak: 2e16,
            bondNotice: 1 days,
            pokeGate: pokeGate,
            pokeBackstop: 6 hours,
            pokeCooldown: 5 minutes,
            pokeRewardBps: 800,
            feePhi: 1e17,
            vestSecs: 21 days,
            sessionDev: 1e16, // 1%
            baseFee: 3000,
            capFee: 30_000,
            alpha: 5e17,
            behindPerYear: 2e16, // 2% a year behind full range
            behindWindow: 30 days,
            runLossPerDay: 5e13, // 0.005% of the fund a day, whoever loses it
            // the admission rule: a sleeve may open only while the pool's participation margin says its fees cover
            // its loss (s^2 <= 1). see src/lib/Margin.sol and research/peg/RESULTS.md
            marginMaxS2: 1e18,
            marginBar: 1 hours // eight of these are the window
        });
        if (k == PoolClass.VolatileLow) {
            c.w0 = 0; // no sleeves, the dynamic fee is the product
            c.baseFee = 500;
        } else if (k == PoolClass.Stable) {
            // the one place the evidence pays: a 1bp band on a pegged pair. sleeves are allowed here, and the
            // margin gate below is what decides whether a given peg is close enough to trade
            c.w0 = 1e16;
            c.tau = 5e15;
            c.sessionDev = 2e15;
            c.baseFee = 100;
            c.capFee = 100;
            c.alpha = 0;
        }
    }
}
