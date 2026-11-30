// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {LabStrategy} from "../base/LabStrategy.sol";

// CUSTOM CURVE: no pool position at all. fills small swaps itself at the feed price less a spread
// (beforeSwapReturnDelta). big ones go to the pool
contract FeedQuoter is LabStrategy {
    uint256 internal constant SPREAD_BPS = 4; // the pool charges 5

    function name() external pure override returns (string memory) {
        return "own quote at feed - 0.04%";
    }

    function usesSwapHooks() external pure override returns (bool) {
        return true;
    }

    function _beforeSwap(address, IPoolManager.SwapParams calldata p) internal view override returns (SwapPlan memory plan) {
        // only takes trades up to half of what we started with on that side
        if (p.amountSpecified >= 0 || uint256(-p.amountSpecified) > (p.zeroForOne ? capital0 : capital1) / 2) return plan;
        uint256 amountIn = uint256(-p.amountSpecified);
        uint160 f = _feedPrice();
        uint256 out = p.zeroForOne
            ? FullMath.mulDiv(FullMath.mulDiv(amountIn, f, 1 << 96), f, 1 << 96)
            : FullMath.mulDiv(FullMath.mulDiv(amountIn, 1 << 96, f), 1 << 96, f);
        out = (out * (10_000 - SPREAD_BPS)) / 10_000;
        (uint256 a0, uint256 a1) = _bal();
        if (out > (p.zeroForOne ? a1 : a0)) return plan;
        plan.fillIn = amountIn;
        plan.fillOut = out;
    }
}
