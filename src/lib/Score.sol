// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";
import {FixedPoint96} from "v4-core/libraries/FixedPoint96.sol";

// scoring maths for one epoch: hedged return, excess over the controls, executed fraction, value of a range.
// WAD (1e18) everywhere except prices (X96) and token amounts. no storage, so it stays an internal lib;
// we can pull it out if the hook ever gets too big
library Score {
    using SafeCast for uint256;

    uint256 internal constant WAD = 1e18;

    error ZeroPrice();
    error BadDelta();

    // (now/then)^2 as WAD, from two sqrt prices on any common scale
    function priceRatio(uint160 sqrtNow, uint160 sqrtThen) internal pure returns (uint256) {
        if (sqrtThen == 0) revert ZeroPrice();
        uint256 r = FullMath.mulDiv(sqrtNow, WAD, sqrtThen);
        return FullMath.mulDiv(r, r, WAD);
    }

    // h = (V1/V0 - 1) - delta0 * (R1/R0 - 1), delta fixed at the start of the segment.
    // an empty sleeve (navS == 0) scores 0
    //
    // "price move taken out". a sleeve that holds some ETH gains when ETH rises, and that is the market, not skill:
    //
    //   what it really made          V1/V0 - 1
    //   minus what its ETH share     delta0 * (R1/R0 - 1)       holding that share through the move would have made
    //   = h, the part that isn't just the price
    //
    //   ETH +10%, a sleeve that is 50% ETH and ends +5%  ->  h = 5% - 0.5 * 10% = 0
    function hedged(uint256 navS, uint256 deltaS, uint256 navE, uint256 ratio) internal pure returns (int256) {
        if (navS == 0) return 0;
        if (deltaS > WAD) revert BadDelta();
        int256 ret = FullMath.mulDiv(navE, WAD, navS).toInt256() - int256(WAD);
        int256 move = ratio.toInt256() - int256(WAD);
        return ret - _floorDiv(int256(deltaS) * move, int256(WAD));
    }

    function exposurePnl(uint256 token0Value, uint256 ratio) internal pure returns (int256) {
        if (ratio >= WAD) return FullMath.mulDiv(token0Value, ratio - WAD, WAD).toInt256();
        return -FullMath.mulDiv(token0Value, WAD - ratio, WAD).toInt256();
    }

    function exposurePnlSigned(int256 token0Value, uint256 ratio) internal pure returns (int256) {
        if (token0Value >= 0) return exposurePnl(uint256(token0Value), ratio);
        return -exposurePnl(uint256(-token0Value), ratio);
    }

    function hedgedSigned(uint256 navS, int256 token0Value, uint256 navE, uint256 ratio)
        internal pure returns (int256)
    {
        return hedgedSegmentsSigned(navS, navE, 0, token0Value, ratio);
    }

    function hedgedSegmentsSigned(uint256 navS, uint256 navE, int256 carry, int256 token0Value, uint256 ratio)
        internal pure returns (int256)
    {
        if (navS == 0) return 0;
        int256 ret = FullMath.mulDiv(navE, WAD, navS).toInt256() - int256(WAD);
        int256 explained = carry + exposurePnlSigned(token0Value, ratio);
        uint256 magnitude = explained >= 0 ? uint256(explained) : uint256(-explained);
        int256 hedge = FullMath.mulDiv(magnitude, WAD, navS).toInt256();
        return ret - (explained >= 0 ? hedge : -hedge);
    }

    function hedgedSegments(uint256 navS, uint256 navE, int256 carry, uint256 token0Value, uint256 ratio)
        internal pure returns (int256)
    {
        if (navS == 0) return 0;
        int256 ret = FullMath.mulDiv(navE, WAD, navS).toInt256() - int256(WAD);
        int256 explained = carry + exposurePnl(token0Value, ratio);
        uint256 magnitude = explained >= 0 ? uint256(explained) : uint256(-explained);
        int256 hedge = FullMath.mulDiv(magnitude, WAD, navS).toInt256();
        return ret - (explained >= 0 ? hedge : -hedge);
    }

    // best control to beat: max of the full-range twin, the frozen own entry and the incumbent
    // (the incumbent itself has no incumbent to beat, hasIncumbent = false)
    function benchmark(int256 hFull, int256 hOwn, int256 hInc, bool hasIncumbent) internal pure returns (int256 b) {
        b = hFull > hOwn ? hFull : hOwn;
        if (hasIncumbent && hInc > b) b = hInc;
    }

    // x = h_cand - best control
    function excess(int256 hCand, int256 hFull, int256 hOwn, int256 hInc, bool hasIncumbent) internal pure returns (int256) {
        return hCand - benchmark(hFull, hOwn, hInc, hasIncumbent);
    }

    // c = candW / (w0 * W): what the stress cap really lets it hold over what wealth alone would. capped at 1, 0 if
    // the allowance is 0. taken when the epoch opens and never redone at close
    function executedFraction(uint256 candW, uint256 w0, uint256 wealth) internal pure returns (uint256) {
        uint256 allowance = FullMath.mulDiv(w0, wealth, WAD);
        if (allowance == 0) return 0;
        uint256 c = FullMath.mulDiv(candW, WAD, allowance);
        return c > WAD ? WAD : c;
    }

    // dollar excess for the fee. real money, so no clip here
    function dollarGain(uint256 navEpoch, int256 x) internal pure returns (int256) {
        return _floorDiv(navEpoch.toInt256() * x, int256(WAD));
    }

    function _floorDiv(int256 a, int256 d) private pure returns (int256 q) {
        q = a / d;
        if (a % d != 0 && a < 0) q -= 1;
    }

    // value of liquidity L over [a, b] if the pool sat at the outside price R (token1 units), plus the token0 part.
    // uniswap's own amount maths, rounded down, never the pool's spot price
    function valueAtR(uint128 L, uint160 sqrtA, uint160 sqrtB, uint160 sqrtR) internal pure returns (uint256 value, uint256 token0Value) {
        uint160 s = sqrtR < sqrtA ? sqrtA : (sqrtR > sqrtB ? sqrtB : sqrtR);   // out of range: all one token
        uint256 x = SqrtPriceMath.getAmount0Delta(s, sqrtB, L, false);
        uint256 y = SqrtPriceMath.getAmount1Delta(sqrtA, s, L, false);
        token0Value = FullMath.mulDiv(FullMath.mulDiv(x, sqrtR, FixedPoint96.Q96), sqrtR, FixedPoint96.Q96);
        value = token0Value + y;
    }

    // token0 share of the value, 0 for an empty sleeve
    function delta(uint256 value, uint256 token0Value) internal pure returns (uint256) {
        return value == 0 ? 0 : FullMath.mulDiv(token0Value, WAD, value);
    }
}
