// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {ICanaryTypes} from "../interfaces/ICanaryHook.sol";

//@audit
// Normal / Degraded / Frozen as a plain function of what we can see right now.
// no keeper needed, whoever calls poke or an action just evaluates it and stores the result
//
//                  feed fresh and gap <= tau
//        ┌─────────────────────────────────────────────┐
//        v                                             │
//     Normal ──feed old, or gap > tau──> Degraded ──still bad after freezeAfter──> Frozen
//        ^                                  │                                        │
//        └─── back below 3/4 of tau ────────┘<──────────── ok again ────────────────┘
//
//   a feed that reverted, said 0 or is from the future goes straight to Frozen
library Modes {
    struct Params {
        uint256 maxAge; // feed older than this = degraded
        uint256 tau; // pool vs feed gap, WAD fraction (2e16 = 2%)
        uint256 freezeAfter; // degraded for longer than this = frozen
    }

    // once degraded we only go back to normal below 3/4 of tau, otherwise it flaps around the line
    uint256 internal constant EXIT_NUM = 3;
    uint256 internal constant EXIT_DEN = 4;

    // feedBad = oracle reverted, answered 0 or gave a time in the future
    // degradedSince is 0 when we think we are fine
    // looked at in this order:
    //   feed bad                  ──> Frozen
    //   feed fresh and gap <= tau ──> Normal     (tau is 3/4 of itself once we are not Normal, so it can't flap)
    //   otherwise start the clock ──> Degraded, until freezeAfter has passed, then Frozen
    function evaluate(
        ICanaryTypes.Mode prev,
        uint256 feedAge,
        uint256 dev,
        bool feedBad,
        uint256 degradedSince,
        uint256 nowTs,
        Params memory p
    ) internal pure returns (ICanaryTypes.Mode m, uint256 since) {
        since = degradedSince;

        if (feedBad) {
            if (since == 0) since = nowTs;
            return (ICanaryTypes.Mode.Frozen, since);
        }

        uint256 tau = prev == ICanaryTypes.Mode.Normal ? p.tau : (p.tau * EXIT_NUM) / EXIT_DEN;
        bool stale = feedAge > p.maxAge;
        if (!stale && dev <= tau) return (ICanaryTypes.Mode.Normal, 0);

        if (since == 0) since = nowTs;

        // a feed this old has been stale for at least freezeAfter, even if nobody looked in between
        if (stale && feedAge > p.maxAge + p.freezeAfter) return (ICanaryTypes.Mode.Frozen, since);
        if (nowTs - since > p.freezeAfter) return (ICanaryTypes.Mode.Frozen, since);
        return (ICanaryTypes.Mode.Degraded, since);
    }
}
