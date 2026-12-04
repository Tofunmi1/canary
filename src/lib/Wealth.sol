// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

// the betting step from spec item 2:  W' = min(M, W * (1 + c * max(x, -b) / b))
// c is fixed before the epoch opens (not at scoring time), that is the whole point of it.
// everything rounds down so rounding can only slow a sleeve down, never speed it up.
// checks: research/CANARY_PROOFS.md, floorcheck.py and test/Differential.t.sol
//
//   W' / W
//    1+c ┤                          ·      keeps rising past x = b: only M stops it
//        │                    ·
//     1  ┼ - - - - - - - ·
//        │            ·
//    1-c ┼ ─ ─ ─ ─ ·                       below -b it is clipped: one bad epoch costs at most c of W
//        └──────────┬────────┬──────────  x
//                  -b        0 .. b
library Wealth {
    uint256 internal constant WAD = 1e18;

    error BadFraction();
    error BadClip();

    function step(uint256 w, int256 x, uint256 b, uint256 c, uint256 cap) internal pure returns (uint256) {
        if (c > WAD) revert BadFraction();
        if (b == 0 || b > uint256(type(int256).max)) revert BadClip();
        int256 nb = -int256(b);
        int256 xc = x < nb ? nb : x;                                  // the clip, nothing scores below -b
        int256 f = int256(WAD) + _floorDiv(int256(c) * xc, int256(b)); // 1 + c*xc/b. never negative because c <= 1
        uint256 nw = (w * uint256(f)) / WAD;                          // rounds down
        return nw > cap ? cap : nw;
    }

    // w0 * W, before the stress cap
    function weight(uint256 w0, uint256 w) internal pure returns (uint256) {
        return (w0 * w) / WAD;
    }

    function _floorDiv(int256 a, int256 d) private pure returns (int256 q) {
        q = a / d;
        if ((a % d != 0) && ((a < 0) != (d < 0))) q -= 1;
    }
}
