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

// RUN ME:   forge test --match-contract WideBandExample -vv
// the same contract as the stable band, run wide. one +-20% range, opened once, held through trends. the fixture
// pool has a 60 tick spacing, so 2,000 ticks snaps to 1,980 (about +-20%). NOTHING here says it earns.
contract WideBandExample is Fixture {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    SB sb;
    uint32 id;

    int24 constant HALF = 1_980;
    int24 constant GUARD = 90;
    int24 constant STOP = 3_000;

    function setUp() public override {
        super.setUp();
        sb = new SB(c, manager, oracle, key.toId(), key.tickSpacing);
        c.bootstrap(0, 500e18, 500e18, address(this));
        id = c.openSleeve(0, address(sb), 9e18, MIN_BOND);
        sb.configure(id, sb.wideDefaults());
        _wait(10 minutes);
    }

    function test_1_opensOneWideBandAndHoldsItThroughATrend() public {
        _run();
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges.length, 1);
        assertEq(s.ranges[0].lo, -HALF);
        assertEq(s.ranges[0].hi, HALF);
        assertEq(sb.state(id).centre, 0);

        // a 25% climb in four steps, pool and feed together. the band does not move
        for (uint256 i; i < 4; ++i) {
            _move(600, 10 minutes);
            vm.expectRevert(SB.NothingToDo.selector);
            _run();
        }
        Sleeve memory after_ = c.getSleeve(id);
        assertEq(after_.ranges.length, 1);
        assertEq(after_.ranges[0].lo, -HALF, "never re-centred");
        assertEq(after_.ranges[0].L, s.ranges[0].L, "never resized");
        assertEq(sb.state(id).centre, 0);
        assertEq(sb.state(id).half, HALF);
        _assertSolvent();
    }

    // the wide band is not cut down by the stress cap: a +-20% band behaves close enough to full range in a gap
    function test_2_usesTheWholeSleeve() public {
        _run();
        uint256 inRanges = _inRanges();
        uint256 total = c.sleeveValue(id);
        assertGt(inRanges, 0);
        assertGt(inRanges, (total * 9) / 10, "almost all of the sleeve is in the band");
        _assertSolvent();
    }

    function test_3_pullsWhenThePoolIsPushed() public {
        _run();
        _swapToTick(95); // 0.95% off the feed: inside the hook's 1% session limit, past the 0.9% guard
        vm.expectEmit(true, false, false, true, address(sb));
        emit SB.Pulled(id, 95);
        _run();
        assertEq(c.getSleeve(id).ranges.length, 0);
        assertTrue(sb.state(id).out);

        _swapToTick(0);
        vm.expectRevert(SB.NothingToDo.selector);
        _run(); // inside the hour

        _wait(61 minutes);
        _run();
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges.length, 1);
        assertEq(s.ranges[0].lo, -HALF, "back on the same band");
        assertFalse(sb.state(id).out);
        _assertSolvent();
    }

    function test_4_aRegimeBreakStopsItAndOnlyResetBringsItBack() public {
        _run();
        _move(3_100, 10 minutes);
        vm.expectEmit(true, false, false, true, address(sb));
        emit SB.Stopped(id, 3_100);
        _run();
        assertEq(c.getSleeve(id).ranges.length, 0);
        assertTrue(sb.state(id).stopped);

        _move(-3_100, 10 minutes);
        vm.expectRevert(SB.AlreadyStopped.selector);
        _run();

        sb.reset(id);
        _run();
        assertFalse(sb.state(id).stopped);
        assertEq(sb.state(id).centre, 0);
        assertEq(c.getSleeve(id).ranges.length, 1);
        _assertSolvent();
    }

    function test_5_gasOfAWideOpen() public {
        uint256 g = gasleft();
        _run();
        console2.log("gas, wide open:", g - gasleft());
        g = gasleft();
        try c.run(id, "") {} catch {}
        console2.log("gas, nothing:  ", g - gasleft());
    }

    /// forge-config: default.fuzz.runs = 30
    function testFuzz_trendsNeverBreakACanaryRule(uint256 seed) public {
        uint256 ran;
        for (uint256 i; i < 30; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            int24 step = int24(int256(r % 801)) - 400;
            _move(step, 1 minutes + ((r >> 32) % 20 minutes));
            if ((r >> 64) % 5 == 0) _swapToTick(_tick() + int24(int256((r >> 96) % 141)) - 70);

            if (!c.getSleeve(id).active) break;
            try c.run(id, "") {
                ++ran;
                assertLe(c.getSleeve(id).ranges.length, 1);
            } catch (bytes memory why) {
                _mustBeOurs(why);
            }
            if (sb.state(id).stopped && (r >> 128) % 4 == 0) {
                sb.reset(id);
                try c.run(id, "") {} catch (bytes memory why) {
                    _mustBeOurs(why);
                }
            }
        }
        assertGt(ran, 0);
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
