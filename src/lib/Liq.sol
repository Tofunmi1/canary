// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {FullMath} from "v4-core/libraries/FullMath.sol";

// how much liquidity a pair of token amounts buys over a range at a given price.
// same formula as uniswap's LiquidityAmounts, rewritten here because that one lives outside v4-core/src
library Liq {
    uint256 internal constant Q96 = 1 << 96;

    error Overflow128();

    // the smaller of the two sides decides, whatever is left over of the other token isnt used.
    // sqrtA and sqrtB must differ
    function forAmounts(uint160 sqrtP, uint160 sqrtA, uint160 sqrtB, uint256 a0, uint256 a1)
        internal
        pure
        returns (uint128)
    {
        if (sqrtA > sqrtB) (sqrtA, sqrtB) = (sqrtB, sqrtA);
        uint256 l;
        if (sqrtP <= sqrtA) {
            l = _l0(a0, sqrtA, sqrtB);
        } else if (sqrtP < sqrtB) {
            uint256 x = _l0(a0, sqrtP, sqrtB);
            uint256 y = _l1(a1, sqrtA, sqrtP);
            l = x < y ? x : y;
        } else {
            l = _l1(a1, sqrtA, sqrtB);
        }
        if (l > type(uint128).max) revert Overflow128();
        return uint128(l);
    }

    function _l0(uint256 a0, uint160 sA, uint160 sB) private pure returns (uint256) {
        return FullMath.mulDiv(a0, FullMath.mulDiv(sA, sB, Q96), sB - sA);
    }

    function _l1(uint256 a1, uint160 sA, uint160 sB) private pure returns (uint256) {
        return FullMath.mulDiv(a1, Q96, sB - sA);
    }
}
