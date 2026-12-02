// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import "forge-std/Test.sol";

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolId} from "v4-core/types/PoolId.sol";

import {ICanary} from "../src/interfaces/ICanary.sol";
import {IRefOracle} from "../src/interfaces/IRefOracle.sol";
import {StableBand as SB} from "../src/periphery/StableBand.sol";
import {StableLadder as SL} from "../src/periphery/StableLadder.sol";

// the defaults a curator gets if they do not configure anything. these are the numbers the replay was run at, and
// they were wrong once: guardTicks was spacing * 3, which is 0.03% at a 1 bp spacing, while the comment on the line
// above promised 0.3%. the replayed guard was 50 bp, and the measured |pool - reference| on USDC/USDT is 7.65 bp at
// the median, so a 3 bp guard pulls on ordinary noise. the strategy would have sat out most of the window and would
// not have been the strategy that was measured. these tests pin the intent, not just the value.
contract StableDefaultsTest is Test {
    // a 1 bp tick spacing pool, which is what the replay used and what the header comment refers to
    int24 constant SPACING = 1;

    function _band() internal returns (SB) {
        return new SB(ICanary(address(0)), IPoolManager(address(0)), IRefOracle(address(0)),
            PoolId.wrap(bytes32(0)), SPACING);
    }

    function _ladder() internal returns (SL) {
        return new SL(ICanary(address(0)), IPoolManager(address(0)), IRefOracle(address(0)),
            PoolId.wrap(bytes32(0)), SPACING);
    }

    /// a tick is 1.0001, so 30 ticks is 0.3004% -- the "0.3% guard" the comment promises
    function test_bandDefaultGuardIsThirtyTicks() public {
        SB.Config memory k = _band().defaults();
        assertEq(k.guardTicks, SPACING * 30, "band guard should be 0.3% at 1bp spacing");
    }

    /// the guard must not trip on the median pegged-pair excursion (7.65 bp), or the band never holds
    function test_bandDefaultGuardSurvivesMedianStableDeviation() public {
        SB.Config memory k = _band().defaults();
        int24 medianDeviation = 8; // ticks; measured 7.65 bp on USDC/USDT
        assertGt(k.guardTicks, medianDeviation, "guard must sit above ordinary peg noise");
    }

    /// ...but it must still be a guard: a 1% depeg has to trip it
    function test_bandDefaultGuardStillCatchesADepeg() public {
        SB.Config memory k = _band().defaults();
        int24 onePercent = 100; // ticks, about 1%
        assertLt(k.guardTicks, onePercent, "guard must still pull on a depeg");
    }

    /// the band's default width and guard must be consistent: the guard is wider than the band (a band is pulled
    /// only when the pool is further away than the whole band, not on noise inside it)
    function test_bandDefaultGuardWiderThanBand() public {
        SB.Config memory k = _band().defaults();
        assertGt(k.guardTicks, k.halfTicks, "guard should not sit inside the band");
    }

    function test_ladderDefaultGuardMatchesBand() public {
        SL.Config memory k = _ladder().defaults();
        assertEq(k.guardTicks, SPACING * 30, "ladder guard should be 0.3% at 1bp spacing");
        assertGt(k.guardTicks, k.halfTicks[1], "guard should not sit inside the middle leg");
    }

    /// each half width must still be a valid, increasing ladder
    function test_ladderDefaultHalvesAreOrdered() public {
        SL.Config memory k = _ladder().defaults();
        assertLt(k.halfTicks[0], k.halfTicks[1]);
        assertLt(k.halfTicks[1], k.halfTicks[2]);
        assertEq(uint256(k.weightBps[0]) + k.weightBps[1] + k.weightBps[2], 10_000);
    }
}
