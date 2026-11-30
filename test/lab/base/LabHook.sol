// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta, toBeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/types/BeforeSwapDelta.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";
import {LabStrategy} from "./LabStrategy.sol";

// the pool's hook. it hands every swap to the strategy under test, so a strategy can: add and remove liquidity
// around a swap, set the fee, or fill the swap itself at its own price (beforeSwapReturnDelta, a custom curve).
// if the strategy reverts in beforeSwap the swap just goes on without it, and we count it
contract LabHook {
    IPoolManager public immutable manager;
    address public immutable lab;
    LabStrategy public strategy;
    uint256 public hookErrors;
    uint256 public fills;
    uint256 public strategySwaps;
    uint256 public swapGas; // gas spent inside the strategy's two callbacks
    bool public mute; // lab only: pretend the strategy isnt listening, to get the quote without it
    bool public forward;
    bool transient live; // the before call went through, so the after call is owed

    constructor(IPoolManager m, address lab_) {
        manager = m;
        lab = lab_;
    }

    function plug(LabStrategy s) external {
        require(msg.sender == lab);
        strategy = s;
        forward = s.usesSwapHooks();
    }

    function setMute(bool m) external {
        require(msg.sender == lab);
        mute = m;
    }

    function setBaseFee(PoolKey calldata k, uint24 fee) external {
        require(msg.sender == lab);
        manager.updateDynamicLPFee(k, fee);
    }

    function beforeSwap(address sender, PoolKey calldata k, IPoolManager.SwapParams calldata p, bytes calldata)
        external
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        require(msg.sender == address(manager));
        BeforeSwapDelta none = BeforeSwapDeltaLibrary.ZERO_DELTA;
        if (address(strategy) == address(0)) return (this.beforeSwap.selector, none, 0);
        if (sender == address(strategy)) {
            ++strategySwaps; // its own swaps are not shown to it
            return (this.beforeSwap.selector, none, 0);
        }
        if (!forward || mute) return (this.beforeSwap.selector, none, 0);
        uint256 g = gasleft();
        try strategy.hookBeforeSwap(sender, p) returns (LabStrategy.SwapPlan memory plan) {
            swapGas += g - gasleft();
            live = true;
            uint24 fee = plan.fee == 0 ? 0 : plan.fee | LPFeeLibrary.OVERRIDE_FEE_FLAG;
            if (plan.fillIn == 0 || p.amountSpecified >= 0) return (this.beforeSwap.selector, none, fee);
            require(plan.fillIn <= uint256(-p.amountSpecified), "fill too big");
            (Currency cin, Currency cout) = p.zeroForOne ? (k.currency0, k.currency1) : (k.currency1, k.currency0);
            manager.sync(cout);
            strategy.hookPay(cout, plan.fillOut);
            manager.settle();
            manager.take(cin, address(strategy), plan.fillIn);
            ++fills;
            return (this.beforeSwap.selector, toBeforeSwapDelta(int128(int256(plan.fillIn)), -int128(int256(plan.fillOut))), fee);
        } catch {
            ++hookErrors;
            return (this.beforeSwap.selector, none, 0);
        }
    }

    function afterSwap(address sender, PoolKey calldata, IPoolManager.SwapParams calldata p, BalanceDelta d, bytes calldata)
        external
        returns (bytes4, int128)
    {
        require(msg.sender == address(manager));
        if (live && sender != address(strategy)) {
            live = false;
            uint256 g = gasleft();
            strategy.hookAfterSwap(sender, p, d); // if this fails the swap fails: something may be left half done
            swapGas += g - gasleft();
        }
        return (this.afterSwap.selector, 0);
    }
}
