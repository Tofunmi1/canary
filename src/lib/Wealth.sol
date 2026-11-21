// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

/// @title Wealth: the clipped, capital-coupled betting-wealth step (spec item 2)
/// @notice W' = min(M, W * (1 + kappa * c * max(x, -b))), kappa = 1/b.
/// x is the epoch excess (signed WAD fraction of the sleeve's own NAV), b the clip and stop level, c the executed fraction in [0, WAD]
/// that was fixed BEFORE the epoch opened. All results round down, so rounding can only lower wealth.
/// The proofs and the property check live in research/CANARY_PROOFS.md and research/lab/real/pools/floorcheck.py.
library Wealth {
    uint256 internal constant WAD = 1e18;

    error BadFraction();
    error BadClip();

    function step(uint256 w, int256 x, uint256 b, uint256 c, uint256 cap) internal pure returns (uint256) {
        if (c > WAD) revert BadFraction();
        if (b == 0 || b > uint256(type(int256).max)) revert BadClip();
        int256 nb = -int256(b);
        int256 xc = x < nb ? nb : x;                                  // the clip: the score is bounded below by -b
        int256 f = int256(WAD) + _floorDiv(int256(c) * xc, int256(b)); // 1 + c * xc / b, in WAD; >= WAD - c >= 0
        uint256 nw = (w * uint256(f)) / WAD;                          // rounds down
        return nw > cap ? cap : nw;
    }

    /// @notice Weight of a sleeve in the pool during an epoch: w0 * W (before the stress cap), WAD fraction.
    function weight(uint256 w0, uint256 w) internal pure returns (uint256) {
        return (w0 * w) / WAD;
    }

    function _floorDiv(int256 a, int256 d) private pure returns (int256 q) {
        q = a / d;
        if ((a % d != 0) && ((a < 0) != (d < 0))) q -= 1;
    }
}
