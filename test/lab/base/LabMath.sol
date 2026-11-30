// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

library LabMath {
    // token amounts held by L over [lo, hi] when the price is p. rounded down
    function amountsAt(uint160 p, int24 lo, int24 hi, uint128 L) internal pure returns (uint256 a0, uint256 a1) {
        uint160 a = TickMath.getSqrtPriceAtTick(lo);
        uint160 b = TickMath.getSqrtPriceAtTick(hi);
        if (p <= a) {
            a0 = SqrtPriceMath.getAmount0Delta(a, b, L, false);
        } else if (p < b) {
            a0 = SqrtPriceMath.getAmount0Delta(p, b, L, false);
            a1 = SqrtPriceMath.getAmount1Delta(a, p, L, false);
        } else {
            a1 = SqrtPriceMath.getAmount1Delta(a, b, L, false);
        }
    }

    // token0 + token1, in token1, at sqrt price p
    function in1(uint256 a0, uint256 a1, uint160 p) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, p, 1 << 96), p, 1 << 96) + a1;
    }
}
