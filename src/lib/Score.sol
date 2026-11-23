// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";

/// @notice Pure scoring maths for one epoch: hedged return, excess over the benchmarks, executed fraction.
/// @dev Everything is WAD (1e18) fixed point. No storage, so it links into the hook as an internal library or is
/// lifted into a public one if the hook gets close to the size limit (spec item 2, build implication).
library Score {
    using SafeCast for uint256;

    uint256 internal constant WAD = 1e18;

    error ZeroPrice();
    error BadDelta();

    /// @notice (now/then)^2 as WAD: the outside price ratio R1/R0 from two sqrt prices (X96 or any common scale).
    function priceRatio(uint160 sqrtNow, uint160 sqrtThen) internal pure returns (uint256) {
        if (sqrtThen == 0) revert ZeroPrice();
        uint256 r = FullMath.mulDiv(sqrtNow, WAD, sqrtThen);
        return FullMath.mulDiv(r, r, WAD);
    }

    /// @notice Hedged segment return h = (NAV1/NAV0 - 1) - delta0 * (R1/R0 - 1), with delta fixed at the segment start.
    /// @param navS value at segment start (zero means an empty sleeve and scores 0)
    /// @param deltaS token0 value as a fraction of NAV at segment start (WAD, at most 1)
    /// @param navE value at segment end
    /// @param ratio R1/R0 as WAD
    function hedged(uint256 navS, uint256 deltaS, uint256 navE, uint256 ratio) internal pure returns (int256) {
        if (navS == 0) return 0;
        if (deltaS > WAD) revert BadDelta();
        int256 ret = FullMath.mulDiv(navE, WAD, navS).toInt256() - int256(WAD);
        int256 move = ratio.toInt256() - int256(WAD);
        return ret - _floorDiv(int256(deltaS) * move, int256(WAD));
    }

    /// @notice The best control a candidate is compared with: max(full-range twin, frozen own entry, incumbent).
    /// @param hasIncumbent false for the incumbent itself, which has no incumbent control
    function benchmark(int256 hFull, int256 hOwn, int256 hInc, bool hasIncumbent) internal pure returns (int256 b) {
        b = hFull > hOwn ? hFull : hOwn;
        if (hasIncumbent && hInc > b) b = hInc;
    }

    /// @notice Per-epoch excess x = h_cand - max(h_inc, h_full, h_own).
    function excess(int256 hCand, int256 hFull, int256 hOwn, int256 hInc, bool hasIncumbent) internal pure returns (int256) {
        return hCand - benchmark(hFull, hOwn, hInc, hasIncumbent);
    }

    /// @notice Executed fraction c = candW / (w0 * W), snapshotted when the epoch opens and never recomputed at close.
    /// @dev candW is the weight actually in force after the stress cap; w0*W is the allowance wealth would grant.
    /// Result is in [0, WAD]: the cap can only reduce exposure. A zero allowance gives zero.
    function executedFraction(uint256 candW, uint256 w0, uint256 wealth) internal pure returns (uint256) {
        uint256 allowance = FullMath.mulDiv(w0, wealth, WAD);
        if (allowance == 0) return 0;
        uint256 c = FullMath.mulDiv(candW, WAD, allowance);
        return c > WAD ? WAD : c;
    }

    /// @notice Dollar excess over the benchmarks. This is real money for the fee, so it is not clipped.
    function dollarGain(uint256 navEpoch, int256 x) internal pure returns (int256) {
        return _floorDiv(navEpoch.toInt256() * x, int256(WAD));
    }

    function _floorDiv(int256 a, int256 d) private pure returns (int256 q) {
        q = a / d;
        if (a % d != 0 && a < 0) q -= 1;
    }
}
