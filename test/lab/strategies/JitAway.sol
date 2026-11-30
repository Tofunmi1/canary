// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {LabStrategy} from "../base/LabStrategy.sol";

// JUST IN TIME: liquidity that exists for one swap. only shows up when the swap pushes the pool away from the feed
contract JitAway is LabStrategy {
    function name() external pure override returns (string memory) {
        return "swap time liquidity, away from feed";
    }

    function usesSwapHooks() external pure override returns (bool) {
        return true;
    }

    function _beforeSwap(address, IPoolManager.SwapParams calldata p) internal override returns (SwapPlan memory plan) {
        (uint160 spot, int24 t) = _spot();
        uint160 f = _feedPrice();
        if (p.zeroForOne ? spot > f : spot < f) return plan;
        int24 lo = p.zeroForOne ? _floorTick(t) - 60 : _floorTick(t);
        (uint256 a0, uint256 a1) = _bal();
        _addRange(lo, lo + 120, a0, a1);
    }

    function _afterSwap(address, IPoolManager.SwapParams calldata, BalanceDelta) internal override {
        _removeAll();
    }
}
