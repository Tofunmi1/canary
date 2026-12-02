// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";

import "../../src/lib/Types.sol";
import {Score} from "../../src/lib/Score.sol";
import {StableLadder as SL} from "../../src/periphery/StableLadder.sol";
import {Fixture} from "../Fixture.sol";

// RUN ME:   forge test --match-contract StableLadderExample -vv
// the real hook and PoolManager, made up tokens and traders: this shows what the ladder DOES, not that it earns.
// the fixture pool has a 60 tick spacing, so the layers are +-60, +-180 and +-600 ticks here.
contract StableLadderExample is Fixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    SL sl;
    uint32 id;

    function setUp() public override {
        super.setUp();
        sl = new SL(c, manager, oracle, key.toId(), key.tickSpacing);
        c.bootstrap(0, 500e18, 500e18, address(this));
        id = c.openSleeve(0, address(sl), 9e18, MIN_BOND);
        SL.Config memory k = sl.defaults();
        k.halfTicks = [int24(60), 180, 600];
        k.guardTicks = 30;
        k.stopTicks = 900;
        k.reenterTicks = 180;
        sl.configure(id, k);
        _wait(10 minutes);
    }

    function test_opensThreeLayersOnceAndThenDoesNothing() public {
        c.run(id, "");
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges.length, 3, "three layers");
        assertEq(s.ranges[0].hi, 60);
        assertEq(s.ranges[2].hi, 600);
        assertGt(s.ranges[0].L, 0);
        assertGt(s.ranges[1].L, 0);
        assertGt(s.ranges[2].L, 0);
        _move(60, 10 minutes);
        vm.expectRevert(SL.NothingToDo.selector);
        c.run(id, "");
        Sleeve memory after_ = c.getSleeve(id);
        assertEq(after_.ranges.length, 3);
        assertEq(after_.ranges[1].L, s.ranges[1].L, "never resized");
        assertEq(sl.state(id).centre, 0, "never re-centred");
        _assertSolvent();
    }

    function test_pullsEverythingWhenThePoolLeavesTheFeedAndComesBackOnTheSameLayers() public {
        c.run(id, "");
        _swapToTick(60);
        c.run(id, "");
        assertEq(c.getSleeve(id).ranges.length, 0);
        _swapToTick(0);
        vm.expectRevert(SL.NothingToDo.selector);
        c.run(id, "");
        _wait(31 minutes);
        c.run(id, "");
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges.length, 3);
        assertEq(s.ranges[0].lo, -60);
        _assertSolvent();
    }

    function test_stopsForGoodWhenTheFeedWalksAway() public {
        c.run(id, "");
        _move(960, 10 minutes);
        c.run(id, "");
        assertEq(c.getSleeve(id).ranges.length, 0);
        assertTrue(sl.state(id).stopped);
        _move(-960, 10 minutes);
        vm.expectRevert(SL.AlreadyStopped.selector);
        c.run(id, "");
        sl.reset(id);
        c.run(id, "");
        assertEq(c.getSleeve(id).ranges.length, 3, "back after the curator restarts it");
        _assertSolvent();
    }

    function test_theLayersStayInsideTheCapAndTheRestIsIdle() public {
        c.run(id, "");
        uint256 full = _inRanges();
        uint256 total = c.sleeveValue(id);
        assertGt(full, 0);

        SL.Config memory k = sl.config(id);
        k.maxUtilBps = 1_000; // a tenth of what the cap allows
        sl.configure(id, k);
        c.run(id, "");
        uint256 tenth = _inRanges();
        assertGt(tenth, 0);
        assertLt(tenth, full / 5, "well under the full ladder");
        assertGt(c.sleeveValue(id), tenth, "the rest sits idle");
        assertApproxEqRel(c.sleeveValue(id), total, 2e16, "no money lost to the cap");
        _assertSolvent();
    }

    function test_onlyTheCuratorConfiguresAndBadConfigsAreRefused() public {
        SL.Config memory k = sl.config(id);
        vm.prank(address(0xBEEF));
        vm.expectRevert(SL.NotCurator.selector);
        sl.configure(id, k);
        k.weightBps = [uint16(5_000), 3_000, 1_000]; // adds up to 9,000
        vm.expectRevert(SL.BadConfig.selector);
        sl.configure(id, k);
        k = sl.config(id);
        k.halfTicks = [int24(180), 60, 600]; // not narrow to wide
        vm.expectRevert(SL.BadConfig.selector);
        sl.configure(id, k);
    }

    function testFuzz_randomMarket_neverBreaksACanaryRule(uint256 seed) public {
        for (uint256 i; i < 12; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            _move(int24(int256(r % 241)) - 120, 1 minutes + ((r >> 32) % 20 minutes));
            try c.run(id, "") {} catch {}
            _assertSolvent();
        }
    }

    // ----------------------------------------------------------------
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

    function _feed() internal view returns (int24) {
        (uint160 p,) = oracle.latest();
        return TickMath.getTickAtSqrtPrice(p);
    }
}
