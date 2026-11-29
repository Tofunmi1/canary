// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {GenericStrategy} from "../../src/periphery/GenericStrategy.sol";

// the known strategy families as settings of the one contract. widths are in ticks (100 ticks ~ 1%).
// starting points to configure from, none of them is claimed to make money
library StrategyPresets {
    enum Family { Static, Recentre, VolWidth, PassiveRebalance, SingleSided, RangeOrder, Ladder, Skewed, Trend, Defensive }

    uint256 internal constant COUNT = 10;

    function name(Family f) internal pure returns (string memory) {
        if (f == Family.Static) return "static";
        if (f == Family.Recentre) return "recentre";
        if (f == Family.VolWidth) return "vol-width";
        if (f == Family.PassiveRebalance) return "passive-rebal";
        if (f == Family.SingleSided) return "single-sided";
        if (f == Family.RangeOrder) return "range-order";
        if (f == Family.Ladder) return "ladder";
        if (f == Family.Skewed) return "skewed-70";
        if (f == Family.Trend) return "trend-lag";
        return "defensive";
    }

    function build(Family f) internal pure returns (GenericStrategy.Config memory c) {
        // the base: one range of +-3% around the feed, recentred with a swap
        c.half = 300;
        c.driftPct = 50;
        c.cooldown = 1 hours;
        c.targetBps = 5000;
        c.legs = _one(-100, 100, 10_000);

        if (f == Family.Static) {
            c.driftPct = 0;
            c.targetBps = 0;
        } else if (f == Family.VolWidth) {
            c.volMult = 16;
            c.minHalf = 120;
            c.maxHalf = 1800;
        } else if (f == Family.PassiveRebalance) {
            // charm style: a base range, the leftover as a one sided order, never a swap
            c.targetBps = 0;
            c.limitWidth = 120;
            c.driftPct = 25;
        } else if (f == Family.SingleSided) {
            // only ever above the price, from one token
            c.targetBps = 10_000;
            c.legs = _one(25, 125, 10_000); // starts 75 ticks above, clear of the price
        } else if (f == Family.RangeOrder) {
            // nothing but the one sided order. when it fills, the next one goes on the other side
            delete c.legs;
            c.targetBps = 0;
            c.limitWidth = 180;
            c.half = 180;
            c.driftPct = 100;
        } else if (f == Family.Ladder) {
            c.legs = new GenericStrategy.Leg[](3);
            c.legs[0] = GenericStrategy.Leg(-25, 25, 5000);
            c.legs[1] = GenericStrategy.Leg(-100, 100, 3000);
            c.legs[2] = GenericStrategy.Leg(-300, 300, 2000);
        } else if (f == Family.Skewed) {
            c.targetBps = 7000; // keeps more token0
        } else if (f == Family.Trend) {
            c.centre = 1; // the slow average, so it lags the price
            c.driftPct = 25;
        } else if (f == Family.Defensive) {
            c.parkAbove = 40 * 16; // step aside while the typical 5+ minute move is over 0.4%
        }
    }

    function _one(int16 a, int16 b, uint16 w) private pure returns (GenericStrategy.Leg[] memory l) {
        l = new GenericStrategy.Leg[](1);
        l[0] = GenericStrategy.Leg(a, b, w);
    }
}
