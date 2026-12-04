// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {FixedPoint96} from "v4-core/libraries/FixedPoint96.sol";
import {FixedPoint128} from "v4-core/libraries/FixedPoint128.sol";

/// @notice Pure maths for Canary: reference-priced position value, twin fees, and the betting-wealth capacity rule.
/// @dev All prices are sqrt prices in Q64.96 (token1 per token0, raw units). Values are in token1 raw units.
library CanaryMath {
    uint256 internal constant WAD = 1e18;

    // ---------------------------------------------------------------- concentrated-liquidity valuation

    function clipSqrt(uint160 sqrtR, uint160 sqrtA, uint160 sqrtB) internal pure returns (uint160) {
        return sqrtR < sqrtA ? sqrtA : (sqrtR > sqrtB ? sqrtB : sqrtR);
    }

    /// @notice Holdings (token0 = x, token1 = y) of liquidity L over [sqrtA, sqrtB] once the pool price is sqrtR.
    /// Out of range the position is entirely one token (clip), as in the pool's own accounting.
    function holdings(uint128 L, uint160 sqrtA, uint160 sqrtB, uint160 sqrtR)
        internal
        pure
        returns (uint256 x, uint256 y)
    {
        uint160 s = clipSqrt(sqrtR, sqrtA, sqrtB);
        x = FullMath.mulDiv(uint256(L) << FixedPoint96.RESOLUTION, sqrtB - s, sqrtB) / s;
        y = FullMath.mulDiv(L, s - sqrtA, FixedPoint96.Q96);
    }

    /// @notice V_R = x*R + y, token1 units: the claim's value if arbitrage restored the pool price to R.
    /// Equals L[(1/s - 1/s_b) R + (s - s_a)] with s = clip(sqrt R, s_a, s_b). Uses no pool spot price.
    function valueAtR(uint128 L, uint160 sqrtA, uint160 sqrtB, uint160 sqrtR) internal pure returns (uint256) {
        (uint256 x, uint256 y) = holdings(L, sqrtA, sqrtB, sqrtR);
        uint256 rX96 = FullMath.mulDiv(sqrtR, sqrtR, FixedPoint96.Q96);
        return FullMath.mulDiv(x, rX96, FixedPoint96.Q96) + y;
    }

    /// @notice Value of `amount0` of token0 in token1 units at reference sqrt price sqrtR.
    function toToken1(uint256 amount0, uint160 sqrtR) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(amount0, sqrtR, FixedPoint96.Q96), sqrtR, FixedPoint96.Q96);
    }

    // ---------------------------------------------------------------- twin fees

    /// @notice Fees a position (or hypothetical twin) of liquidity L earned while a fee-growth accumulator moved
    /// from `last` to `now_`. Works for feeGrowthGlobal (full-range twin) and feeGrowthInside (range twin).
    /// Same unchecked wrap-around subtraction and rounding as the PoolManager.
    function feeOwed(uint128 L, uint256 now_, uint256 last) internal pure returns (uint256) {
        unchecked {
            return FullMath.mulDiv(now_ - last, L, FixedPoint128.Q128);
        }
    }

    // ---------------------------------------------------------------- betting-wealth capacity rule

    /// @notice s = clip(e / b, -1, 1) in WAD.
    function clipScore(int256 e, uint256 b) internal pure returns (int256 s) {
        s = _floorDiv(e * int256(WAD), int256(b));
        if (s > int256(WAD)) s = int256(WAD);
        else if (s < -int256(WAD)) s = -int256(WAD);
    }

    /// @notice W' = min(cap, floor(W (1 + lam s))). lam in WAD (<= 1), s in WAD within [-1, 1], so the factor is >= 0.
    /// Rounds down everywhere: the computed wealth never exceeds the exact wealth, so the no-edge
    /// supermartingale property (and the 1/M promotion bound) is preserved under integer rounding.
    function wealthStep(uint256 W, int256 s, uint256 lam, uint256 cap) internal pure returns (uint256) {
        int256 f = int256(WAD) + _floorDiv(int256(lam) * s, int256(WAD));
        uint256 nw = FullMath.mulDiv(W, uint256(f), WAD);
        return nw > cap ? cap : nw;
    }

    /// @notice Valid betting step (replaces clipScore + wealthStep): W' = min(cap, W * max(0, 1 + lam * e / b)), e the epoch's
    /// excess over its benchmarks (WAD fraction of the sleeve), NOT clipped. kappa = lam / b.
    /// - Loss floor (always): the lifetime scored P&L is at least -w0 / kappa, less w0 * sum W * (loss - b)^+ for any single epoch
    ///   loss beyond b. A loss beyond b kills the wealth (the factor is floored at 0), and the floor is charged in that term.
    /// - No false promotion (needs every epoch loss <= b): for a curator with no edge W is a nonnegative supermartingale, so
    ///   P(W ever reaches cap) <= 1 / cap (Ville). If losses beyond b are possible this does NOT hold (a strategy earning pennies
    ///   before a rare large loss is promoted far more often); the bound degrades to (1 + delta)^n / cap, delta = kappa E[(loss - b)^+],
    ///   so the stop and the capacity bound carry the protection there. Proofs and checks: research/CANARY_JUDGE_REPLAY.md, section 7.
    /// The old clip made the bet wager on the sign of e, which is invalid for skewed LP returns (many small gains, rare big
    /// losses): a strategy losing 94% a year reached the cap in the replay. Rounds down everywhere.
    function betStep(uint256 W, int256 e, uint256 b, uint256 lam, uint256 cap) internal pure returns (uint256) {
        int256 f = int256(WAD) + _floorDiv(int256(lam) * e, int256(b));
        if (f <= 0) return 0;
        uint256 nw = FullMath.mulDiv(W, uint256(f), WAD);
        return nw > cap ? cap : nw;
    }

    /// @notice Capital weight (WAD fraction of vault NAV) during an epoch: w0 * W_{k-1}.
    function weightWad(uint256 w0, uint256 W) internal pure returns (uint256) {
        return FullMath.mulDiv(w0, W, WAD);
    }

    function _floorDiv(int256 a, int256 b) private pure returns (int256 q) {
        q = a / b;
        if ((a % b != 0) && ((a < 0) != (b < 0))) q -= 1;
    }
}
