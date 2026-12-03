// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {LabStrategy} from "../base/LabStrategy.sol";

// An LP that taxes toxic flow. When a swap pushes the pool TOWARD the oracle (an arbitrageur correcting it), the
// swap pays a fee set from the gap: alpha * gap, clamped to [base, cap]. Every other swap pays the pool's base fee.
// This is the rule the Canary hook applies on its own pool (_dynFee in src/CanaryHook.sol), tested here as a
// strategy on a real recorded pool, which no strategy in this lab has done before.
//
// The question it answers: the lab measured fees / LVR = 0.55 at a flat 5bp fee. A fee that grows with the gap
// charges the flow that causes the loss. If the ratio crosses 1 without turning the flow away, providing liquidity
// can pay. If it does not, "dynamic fee" is a real mechanism that still is not big enough.
abstract contract DynFeeBase is LabStrategy {
    uint256 internal constant WAD = 1e18;
    uint24 internal constant BASE = 500; // 0.05%, the recorded pool's fee
    uint24 internal constant CAP = 30_000; // 3%
    int24 internal lo;
    int24 internal hi;

    // the hook asks every swap through us
    function usesSwapHooks() external pure override returns (bool) {
        return true;
    }

    function _alphaWad() internal view virtual returns (uint256);
    function _half() internal view virtual returns (int24) {
        return 300; // +-3%
    }
    function _trigger() internal view virtual returns (int24) {
        return 150; // move at 1.5%
    }

    function _beforeSwap(address, IPoolManager.SwapParams calldata p)
        internal
        view
        override
        returns (SwapPlan memory plan)
    {
        uint160 f = _feedPrice();
        (uint160 s,) = _spot();
        bool above = s > f;
        if (above != p.zeroForOne) return plan; // not moving toward the feed: leave the base fee
        uint256 r = FullMath.mulDiv(s, WAD, f);
        uint256 ratio = FullMath.mulDiv(r, r, WAD);
        uint256 gap = above ? ratio - WAD : WAD - ratio;
        uint256 f6 = FullMath.mulDiv(FullMath.mulDiv(gap, _alphaWad(), WAD), 1e6, WAD);
        uint256 fee = f6 <= BASE ? uint256(BASE) : (f6 >= CAP ? uint256(CAP) : f6);
        plan.fee = uint24(fee);
    }

    function _onStart() internal override {
        _open();
    }

    function _onBar() internal virtual override {
        int24 mid = (lo + hi) / 2;
        int24 t = _feedTick();
        int24 d = t > mid ? t - mid : mid - t;
        if (d < _trigger()) return;
        _removeAll();
        _open();
    }

    function _open() internal {
        _rebalanceWallet(5000);
        (, int24 t) = _spot();
        int24 half = _half();
        lo = _floorTick(t - half);
        hi = _floorTick(t + half) + 60;
        (uint256 a0, uint256 a1) = _bal();
        _addRange(lo, hi, a0, a1);
    }
}

contract DynFee is DynFeeBase {
    function name() external pure override returns (string memory) {
        return "dyn fee alpha .5, recenter +-3%";
    }

    function _alphaWad() internal pure override returns (uint256) {
        return 5e17;
    }
}

contract DynFeeSoft is DynFeeBase {
    function name() external pure override returns (string memory) {
        return "dyn fee alpha .25, recenter +-3%";
    }

    function _alphaWad() internal pure override returns (uint256) {
        return 25e16;
    }
}

contract DynFeeHard is DynFeeBase {
    function name() external pure override returns (string memory) {
        return "dyn fee alpha .75, recenter +-3%";
    }

    function _alphaWad() internal pure override returns (uint256) {
        return 75e16;
    }
}
