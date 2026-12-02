// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";

import "../../src/lib/Types.sol";
import {Score} from "../../src/lib/Score.sol";
import {StableBand as SB} from "../../src/periphery/StableBand.sol";
import {Fixture} from "../Fixture.sol";

// RUN ME:   forge test --match-contract StableBandExample -vv
// real v4 PoolManager and the real hook. the tokens, the feed and the traders are made up, so NOTHING here says the
// strategy earns. it shows what it DOES: one band, opened once, never moved, pulled when the pool lies, stopped when
// the feed walks away.
//
// the fixture pool has a 60 tick spacing, so the band below is +-2 spacings (about +-1.2%). on a real 1 bp
// usdc/usdt pool the same code runs at +-10 ticks.
contract StableBandExample is Fixture {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    SB sb;
    uint32 id;

    int24 constant HALF = 120;
    int24 constant GUARD = 30;
    int24 constant STOP = 300;
    int24 constant REENTER = 120;

    function setUp() public override {
        super.setUp();
        sb = new SB(c, manager, oracle, key.toId(), key.tickSpacing);
        c.bootstrap(0, 500e18, 500e18, address(this));
        id = c.openSleeve(0, address(sb), 9e18, MIN_BOND);
        SB.Config memory k = sb.defaults();
        k.halfTicks = HALF;
        k.guardTicks = GUARD;
        k.stopTicks = STOP;
        k.reenterTicks = REENTER;
        k.reenterAfter = 30 minutes;
        sb.configure(id, k);
        _wait(10 minutes);
    }

    // =============================================================== the band

    function test_1_opensOneBandAndThenDoesNothing() public {
        _run();
        Sleeve memory s = c.getSleeve(id);
        SB.State memory q = sb.state(id);
        assertEq(s.ranges.length, 1, "one band");
        assertEq(s.ranges[0].lo, -HALF);
        assertEq(s.ranges[0].hi, HALF);
        assertGt(s.ranges[0].L, 0);
        assertEq(q.centre, 0);
        assertEq(q.half, HALF);
        assertFalse(q.out);
        assertFalse(q.stopped);
        assertFalse(q.pending);

        // in the band, so a session has nothing to do. and nothing about the position changes
        _move(60, 10 minutes);
        vm.expectRevert(SB.NothingToDo.selector);
        _run();
        Sleeve memory after_ = c.getSleeve(id);
        assertEq(after_.ranges.length, 1);
        assertEq(after_.ranges[0].L, s.ranges[0].L, "never resized");
        assertEq(after_.ranges[0].lo, s.ranges[0].lo, "never re-centred");
        _assertSolvent();
    }

    function test_2_neverRecentresWhenThePriceWalks() public {
        _run();
        // a slow walk well outside the band but inside the stop. the band stays where it was
        _move(240, 10 minutes);
        vm.expectRevert(SB.NothingToDo.selector);
        _run();
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges.length, 1);
        assertEq(s.ranges[0].lo, -HALF, "the band did not move");
        assertEq(sb.state(id).centre, 0, "the centre did not move");
        _assertSolvent();
    }

    // =============================================================== the pool lies

    function test_3_pullsWhenThePoolLeavesTheFeed() public {
        _run();
        _swapToTick(60); // the pool moves 0.6%, the feed does not. inside the 1% session limit, past the 0.3% guard
        vm.expectEmit(true, false, false, true, address(sb));
        emit SB.Pulled(id, 60);
        _run();
        assertEq(c.getSleeve(id).ranges.length, 0, "out of the pool");
        assertTrue(sb.state(id).out);
        assertFalse(sb.state(id).stopped);

        // no re-entry inside the wait, even with the pool back
        _swapToTick(0);
        vm.expectRevert(SB.NothingToDo.selector);
        _run();

        // after the wait, and only when the pool is honest, it comes back on the SAME band
        _wait(31 minutes);
        _run();
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges.length, 1);
        assertEq(s.ranges[0].lo, -HALF);
        assertEq(s.ranges[0].hi, HALF);
        assertFalse(sb.state(id).out);
        _assertSolvent();
    }

    // =============================================================== the feed walks

    function test_4_stopsOnAFeedDriftAndStaysStopped() public {
        _run();
        _move(320, 10 minutes); // past the 3% stop
        vm.expectEmit(true, false, false, true, address(sb));
        emit SB.Stopped(id, 320);
        _run();
        assertEq(c.getSleeve(id).ranges.length, 0, "out");
        assertTrue(sb.state(id).stopped, "latched");

        // coming back does not undo it. only the curator can
        _move(-320, 10 minutes);
        vm.expectRevert(SB.AlreadyStopped.selector);
        _run();
        assertEq(sb.state(id).centre, 0, "still the old centre");

        sb.reset(id);
        _run();
        SB.State memory q = sb.state(id);
        assertFalse(q.stopped);
        assertEq(q.centre, 0, "re-opened at the feed of the day");
        assertEq(c.getSleeve(id).ranges.length, 1);
        _assertSolvent();
    }

    // =============================================================== the curator, not the market

    function test_5_configureIsTheOnlyWayTheCentreMoves() public {
        _run();
        _move(240, 10 minutes); // inside the stop, outside the band
        vm.expectRevert(SB.NothingToDo.selector);
        _run();

        SB.Config memory k = sb.config(id);
        sb.configure(id, k); // same rules, new open
        _run();
        SB.State memory q = sb.state(id);
        assertEq(q.centre, 240, "opened at the feed of the day");
        assertEq(q.half, HALF);
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges[0].lo, 240 - HALF);
        assertEq(s.ranges[0].hi, 240 + HALF);
        _assertSolvent();
    }

    // =============================================================== the cap

    function test_6_stopsAtTheCapAndLeavesTheRestIdle() public {
        _run();
        uint256 full = _inRanges();
        uint256 total = c.sleeveValue(id);
        assertGt(full, 0);

        SB.Config memory k = sb.config(id);
        k.maxUtilBps = 1_000; // a tenth of what the cap allows
        sb.configure(id, k);
        _run();
        uint256 tenth = _inRanges();
        assertGt(tenth, 0);
        assertLt(tenth, full / 5, "well under the full band");
        assertGt(tenth, full / 20, "but not nothing");
        assertGt(c.sleeveValue(id), tenth, "the rest sits idle");
        assertApproxEqRel(c.sleeveValue(id), total, 2e16, "no money lost to the cap");
        _assertSolvent();
    }

    // =============================================================== who may do what

    function test_7_whoMayDoWhat() public {
        vm.expectRevert(SB.NotHook.selector);
        sb.onSession(id, address(this), "");

        SB.Config memory k = sb.config(id);
        vm.prank(address(0xBAD));
        vm.expectRevert(SB.NotCurator.selector);
        sb.configure(id, k);
        vm.prank(address(0xBAD));
        vm.expectRevert(SB.NotCurator.selector);
        sb.reset(id);

        k.halfTicks = 0;
        vm.expectRevert(SB.BadConfig.selector);
        sb.configure(id, k);

        k = sb.config(id);
        k.stopTicks = k.halfTicks; // a stop at the band edge is not a stop
        vm.expectRevert(SB.BadConfig.selector);
        sb.configure(id, k);

        k = sb.config(id);
        k.maxUtilBps = 10_001;
        vm.expectRevert(SB.BadConfig.selector);
        sb.configure(id, k);
    }

    // =============================================================== a session costs

    function test_8_gasOfASession() public {
        uint256 g = gasleft();
        _run();
        uint256 first = g - gasleft();
        g = gasleft();
        try c.run(id, "") {} catch {}
        uint256 nothing = g - gasleft();
        console2.log("gas, first open:  ", first);
        console2.log("gas, nothing to do:", nothing);
        assertGt(first, 0);
    }

    // =============================================================== random markets

    /// forge-config: default.fuzz.runs = 40
    function testFuzz_randomMarket_neverBreaksACanaryRule(uint256 seed) public {
        uint256 ran;
        for (uint256 i; i < 40; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            int24 step = int24(int256(r % 601)) - 300;
            _move(step, 1 minutes + ((r >> 32) % 20 minutes));

            // now and then the pool is pushed a little off the feed, always inside the hook's session limit
            if ((r >> 64) % 4 == 0) _swapToTick(_tick() + int24(int256((r >> 96) % 141)) - 70);

            Sleeve memory s = c.getSleeve(id);
            if (!s.active) break;
            try c.run(id, "") {
                ++ran;
                assertLe(c.getSleeve(id).ranges.length, 1, "never more than one band");
                if (sb.state(id).stopped) assertEq(c.getSleeve(id).ranges.length, 0, "a stop is out");
            } catch (bytes memory why) {
                _mustBeOurs(why);
            }

            if (sb.state(id).stopped && (r >> 128) % 3 == 0) {
                sb.reset(id);
                try c.run(id, "") {} catch (bytes memory why) {
                    _mustBeOurs(why);
                }
            }
            if (i % 20 == 19) _poke();
        }
        assertGt(ran, 0, "it opened at least once");
        _assertSolvent();
    }

    // =============================================================== helpers

    function _run() internal {
        c.run(id, "");
    }

    function _wait(uint256 secs) internal {
        vm.warp(vm.getBlockTimestamp() + secs);
        oracle.set(oracle.p());
    }

    function _move(int24 ticks, uint256 secs) internal {
        _swapToTick(_feed() + ticks);
        _syncOracle();
        _wait(secs);
    }

    function _swapToTick(int24 target) internal {
        (uint160 p,,,) = manager.getSlot0(key.toId());
        uint160 to = TickMath.getSqrtPriceAtTick(target);
        if (to == p) return;
        swapRouter.swap(key, IPoolManager.SwapParams(to < p, -int256(1e26), to), PoolSwapTest.TestSettings(false, false), "");
    }

    function _feed() internal view returns (int24) {
        return TickMath.getTickAtSqrtPrice(oracle.p());
    }

    function _inRanges() internal view returns (uint256 total) {
        Sleeve memory s = c.getSleeve(id);
        for (uint256 i; i < s.ranges.length; ++i) {
            (uint256 v,) = Score.valueAtR(
                s.ranges[i].L,
                TickMath.getSqrtPriceAtTick(s.ranges[i].lo),
                TickMath.getSqrtPriceAtTick(s.ranges[i].hi),
                oracle.p()
            );
            total += v;
        }
    }

    function _mustBeOurs(bytes memory why) internal pure {
        bytes4 sel = bytes4(why);
        if (sel != SB.NothingToDo.selector && sel != SB.PoolAway.selector && sel != SB.AlreadyStopped.selector) {
            assembly {
                revert(add(why, 32), mload(why))
            }
        }
    }
}
