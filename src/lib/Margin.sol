// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {FullMath} from "v4-core/libraries/FullMath.sol";

// THE PARTICIPATION MARGIN, as a hook can compute it.
//
// Belokon & Berezovskiy (arXiv:2610.28863), Eq. (34), solve the LP's problem as a mean-field game and get one
// dimensionless number per pool:
//
//     sigma_c^2 = 4 * (fees per bar) / (sqrt(q) * L)     the volatility at which fees stop paying for the loss
//     s         = sigma / sigma_c                        the participation margin
//
// s < 1: fees cover the loss at every width, a provider can be paid. s >= 1: no width pays, do not allocate.
//
// the fee rate cancels out, so nothing here needs the fee tier, an oracle for fees, or a fitted constant. The three
// inputs are the pool's own fee growth, its active liquidity and its price.
//
// measured over a window of bars, not one, because one bar's volume and one bar's move are both too noisy to compare:
//
//     s^2 = sum(dtick^2) * ln(1.0001)^2  /  (4 * sum(feeNorm))
//
// with `feeNorm` the pathwise term the paper insists on (Section 5.1). a ratio of window aggregates biases the fee
// side by up to a factor of two, so it is computed per bar and summed, never reconstructed from totals.
//
// everything is in the pool's own raw units. that is the only way the formula is dimensionally right: the fee term
// is token1 per unit liquidity divided by sqrt(price), and both sides then carry the same units as sigma^2.
//
// the library holds no state: the ring buffer and the accumulators live in the hook, so the arithmetic can be
// tested against the offline screen (research/peg/margin.py) without deploying anything.
library Margin {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant Q96 = 1 << 96;
    uint256 internal constant Q128 = 1 << 128;
    // ln(1.0001) in WAD. one tick is 9.999500033330e-5 in log price
    uint256 internal constant LN_TICK = 99_995_000_333_300;
    // a full ring. eight pokes at the six hour backstop is a two day window
    uint256 internal constant WINDOW = 8;

    error BadPrice();

    // the per-bar fee term, in WAD: (token1 fees per unit liquidity) / sqrt(price).
    // growth is fees per unit liquidity scaled by Q128, so feePerL = dgrowth / Q128, mixable only after the
    // token0 side is converted at the pool's own price. dividing by sqrt(q) (== sqrtP / Q96) is what turns it into
    // the same units as a variance.
    function feeNorm(uint256 dG0, uint256 dG1, uint160 sqrtP) internal pure returns (uint256) {
        if (sqrtP == 0) revert BadPrice();
        // token0 fees, valued in token1: dG0 * q, with q = sqrtP^2 / Q96^2
        uint256 v0 = FullMath.mulDiv(FullMath.mulDiv(dG0, sqrtP, Q96), sqrtP, Q96);
        uint256 fee1 = v0 + dG1;                       // token1, per unit liquidity, still Q128 scaled
        // divide by sqrt(q) = sqrtP / Q96, and undo the Q128, and carry 1e18 of headroom
        uint256 a = FullMath.mulDiv(fee1, Q96, sqrtP);
        return FullMath.mulDiv(a, WAD, Q128);
    }

    // s^2 from the two sums. both are sums over the same number of bars, so the count cancels.
    // returns 0 when there is no fee to compare against, which the caller must treat as "no reading", not "free".
    function s2(uint256 sumTickSq, uint256 sumFee) internal pure returns (uint256) {
        if (sumFee == 0) return 0;
        return FullMath.mulDiv(sumTickSq, LN_TICK * LN_TICK, 4 * sumFee);
    }

    // the half width of the range the closed form asks for, in ticks: w*h = 8 g s^2 / (1 - s^2)
    // g is the round trip cost as a share of the position. any width wider than the pool's own range is useless,
    // so the caller clamps to RES_LO / RES_HI.
    function halfTicks(uint256 s2_, uint256 g) internal pure returns (int24) {
        if (s2_ >= WAD) return 0;                       // no width pays
        uint256 w = FullMath.mulDiv(8 * g, s2_, WAD - s2_);   // in log price, WAD
        uint256 t = w / LN_TICK;
        if (t > uint256(uint24(type(int24).max))) return type(int24).max;
        return int24(uint24(t));
    }

    // pack a sample into one word: the tick in the top 24 bits, the fee term in the rest.
    // the fee term is WAD-scaled and a bar's worth of it is far below 2^232, so this is lossless in practice;
    // the high bit of the tick is the sign, which is why it is stored as a 24 bit two's complement value.
    function pack(int24 tick, uint256 fee) internal pure returns (uint256) {
        if (fee >= (1 << 232)) revert BadPrice();
        return (uint256(uint24(int24(tick))) << 232) | fee;
    }

    function tickOf(uint256 word) internal pure returns (int24) {
        return int24(uint24(word >> 232));
    }

    function feeOf(uint256 word) internal pure returns (uint256) {
        return word & ((1 << 232) - 1);
    }

    // the ring: one sample per bar, each one word, [ tick | fee earned since the sample before ]
    //
    //     oldest                                                          newest (head)
    //   ┌─────────┬─────────┬─────────┬─────────┬─────────┬─────────┬─────────┬─────────┐
    //   │ t0      │ t1  f1  │ t2  f2  │ t3  f3  │ t4  f4  │ t5  f5  │ t6  f6  │ t7  f7  │
    //   └─────────┴─────────┴─────────┴─────────┴─────────┴─────────┴─────────┴─────────┘
    //     the ticks give the steps (t1-t0), (t2-t1) ... and the fees pair with them: f1 .. f7 (t0's fee is outside)
    //     a new bar overwrites the oldest, so nothing shifts
    //
    //   s^2 = sum(step^2) * ln(1.0001)^2 / (4 * sum(f))      s^2 <= 1: fees can pay for the risk    > 1: no width can
    //
    // sum of squared tick changes across the ring, in tick^2. `head` is the index of the newest sample and `count`
    // how many are live, so the newest bar can be written without moving the seven behind it (a shift would be eight
    // sstores on the one call that has to stay cheap).
    function tickVariance(uint256[WINDOW] storage ring, uint256 head, uint256 count)
        internal
        view
        returns (uint256 sum)
    {
        if (count < 2) return 0;
        uint256 idx = (head + WINDOW + 1 - count) % WINDOW; // the oldest live sample
        int24 prev = tickOf(ring[idx]);
        for (uint256 i = 1; i < count; ++i) {
            idx = (idx + 1) % WINDOW;
            int24 cur = tickOf(ring[idx]);
            int256 d = int256(cur) - int256(prev);
            sum += uint256(d * d);
            prev = cur;
        }
    }

    // the fee terms that pair with those steps. each sample carries the fee earned since the sample before it, so
    // the oldest one's term belongs to an interval outside the window and is not counted: count - 1 terms, not count.
    function feeSum(uint256[WINDOW] storage ring, uint256 head, uint256 count) internal view returns (uint256 sum) {
        if (count < 2) return 0;
        uint256 idx = (head + WINDOW + 1 - count) % WINDOW;
        for (uint256 i; i < count; ++i) {
            if (i != 0) sum += feeOf(ring[idx]);
            idx = (idx + 1) % WINDOW;
        }
    }
}
