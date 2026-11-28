// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {ICanaryStrategy} from "../interfaces/ICanaryStrategy.sol";
import {ICanary} from "../interfaces/ICanary.sol";

// for a curator who just wants to send a list of moves. NOT part of the core: it is one strategy among any number.
// only the sleeve's own curator gets listened to, and it keeps no state, so one deployment serves every sleeve
contract BatchStrategy is ICanaryStrategy {
    struct Op {
        bool isSwap;
        int24 lo; // lp
        int24 hi;
        bool zeroForOne; // swap
        int256 amount; // lp: liquidity change. swap: amountSpecified
        uint160 priceLimit; // swap
        int256 minGot; // swap: least we accept of the token we receive
    }

    ICanary public immutable hook;

    error NotHook();
    error NotCurator();
    error TooLittle();

    constructor(ICanary hook_) {
        hook = hook_;
    }

    function onSession(uint32 id, address caller, bytes calldata data) external {
        if (msg.sender != address(hook)) revert NotHook();
        if (caller != hook.getSleeve(id).curator) revert NotCurator();
        Op[] memory ops = abi.decode(data, (Op[]));
        for (uint256 i; i < ops.length; ++i) {
            Op memory o = ops[i];
            if (o.isSwap) {
                (int256 g0, int256 g1) = hook.swap(o.zeroForOne, o.amount, o.priceLimit);
                if ((o.zeroForOne ? g1 : g0) < o.minGot) revert TooLittle();
            } else {
                hook.lp(o.lo, o.hi, o.amount);
            }
        }
    }
}
