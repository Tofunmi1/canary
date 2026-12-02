// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";

import "../../src/lib/Types.sol";
import {Score} from "../../src/lib/Score.sol";
import {AdaptiveMarketMaker as AMM} from "../../src/periphery/AdaptiveMarketMaker.sol";
import {Fixture} from "../Fixture.sol";

// RUN ME:   forge test --match-contract AdaptiveMMExample -vv
// real v4 PoolManager and the real hook. the tokens, the feed and the traders are made up, so NOTHING here says the
// strategy earns. it shows what it DOES
contract AdaptiveMMExample is Fixture {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    AMM mm;
    uint32 id;

    function setUp() public override {
        super.setUp();
        mm = new AMM(c, manager, oracle, key.toId(), key.tickSpacing);
        c.bootstrap(0, 500e18, 500e18, address(this));
        id = c.openSleeve(0, address(mm), 9e18, MIN_BOND);
        mm.configure(id, mm.defaults());
        _wait(10 minutes);
    }

    // =============================================================== the scenarios

    function test_1_calmMarket_fiveRanges() public {
        _quiet(6);
        _run();
        _show("calm market");
        assertEq(c.getSleeve(id).ranges.length, 5);
        assertEq(uint256(mm.state(id).regime), uint256(AMM.Regime.Calm));
        _assertOrdersDontCrossTheFeed();
        _assertSolvent();
    }

    function test_2_priceWalksUp_itLeansTheOtherWay() public {
        _quiet(3);
        _run();
        _show("start");
        for (uint256 i; i < 5; ++i) {
            _move(60, 10 minutes); // a slow climb, nothing that counts as a jump
        }
        _run();
        _show("after a slow climb: it sold token0 on the way up");
        AMM.State memory s = mm.state(id);
        assertLt(s.lean, 0, "now short of token0");
        assertGt(s.centre, _feed(), "so the quotes lean UP, to buy it back sooner");
        (int24 bidGap, int24 askGap) = _orderGaps();
        assertLt(bidGap, askGap, "the buy order sits closer than the sell order");
        _assertOrdersDontCrossTheFeed();
    }

    function test_3_choppyMarket_widerAndNoCore() public {
        _quiet(3);
        _run();
        int24 calmHalf = mm.state(id).half;
        for (uint256 i; i < 12; ++i) {
            _move(i % 2 == 0 ? int24(200) : int24(-200), 5 minutes);
        }
        _run();
        _show("choppy: wide, defensive, no core layer");
        AMM.State memory s = mm.state(id);
        assertEq(uint256(s.regime), uint256(AMM.Regime.Defensive));
        assertGt(s.half, calmHalf * 2);
        assertEq(c.getSleeve(id).ranges.length, 4);
        _assertOrdersDontCrossTheFeed();
    }

    function test_4_jump_allOut_thenCarefullyBack() public {
        _quiet(3);
        _run();
        _move(350, 5 minutes);
        _run();
        _show("a 3.5% jump: everything out");
        assertEq(c.getSleeve(id).ranges.length, 0);
        assertEq(uint256(mm.state(id).regime), uint256(AMM.Regime.Out));

        vm.expectRevert(AMM.NothingToDo.selector);
        c.run(id, "");

        _quiet(4); // 40 minutes
        _run();
        _show("40 quiet minutes later: back, defensive");
        assertEq(uint256(mm.state(id).regime), uint256(AMM.Regime.Defensive));
        assertGt(c.getSleeve(id).ranges.length, 0);

        for (uint256 i; i < 150; ++i) {
            _quiet(1); // another day of nothing happening
        }
        _run();
        _show("a quiet day later: calm again");
        assertEq(uint256(mm.state(id).regime), uint256(AMM.Regime.Calm));
        assertEq(c.getSleeve(id).ranges.length, 5);
        _assertSolvent();
    }

    function test_5_itReadsTheDepthAroundIt() public {
        _quiet(3);
        _run();
        int24 before = mm.state(id).tilt;
        // somebody else puts a lot of liquidity just above the price
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(60, 960, 3e22, 0), "");
        _wait(11 minutes);
        mm.configure(id, mm.defaults()); // new rules requote at once
        _run();
        _show("a wall of liquidity above: the middle layer reaches further down");
        int24 tilt = mm.state(id).tilt;
        console2.log(string.concat("tilt before ", vm.toString(int256(before)), " bps, after ", vm.toString(int256(tilt)), " bps"));
        assertGt(tilt, before + 500);
        assertLe(tilt, 2500, "never past the limit, however big the wall");
    }

    function test_6_badlyLopsided_itSwapsWithinTheFeedLimit() public {
        _quiet(3);
        _run();
        bool swapped;
        for (uint256 i; i < 14 && !swapped; ++i) {
            _move(180, 20 minutes);
            vm.recordLogs();
            try c.run(id, "") {} catch (bytes memory why) {
                _mustBeOurs(why);
            }
            swapped = _sawSwap();
        }
        assertTrue(swapped, "far enough up it holds almost only token1, and trades some back");
        _show("after the rebalancing swap");
        assertLe(_abs(_tick() - _feed()), 50, "the swap cant take the pool past the feed limit");
        _assertSolvent();
    }

    // what a session costs. automatic runs (from inside a swap) are capped at 900k, so this one needs a keeper
    function test_gasOfASession() public {
        _quiet(3);
        uint256 g = gasleft();
        _run();
        uint256 first = g - gasleft();
        for (uint256 i; i < 3; ++i) {
            _move(60, 11 minutes);
        }
        g = gasleft();
        _run();
        uint256 again = g - gasleft();
        console2.log("gas, first quote:", first);
        console2.log("gas, requote:    ", again);
        assertGt(again, 900_000);
    }

    // =============================================================== guards

    function test_wontQuoteAPushedPool() public {
        _quiet(3);
        _swapToTick(80); // pool moves, feed doesnt
        vm.expectPartialRevert(AMM.PoolAway.selector);
        c.run(id, "");
    }

    function test_whoMayDoWhat() public {
        vm.expectRevert(AMM.NotHook.selector);
        mm.onSession(id, address(this), "");

        AMM.Config memory cfg = mm.defaults();
        vm.prank(address(0xBAD));
        vm.expectRevert(AMM.NotCurator.selector);
        mm.configure(id, cfg);

        cfg.skewBps = 5001;
        vm.expectRevert(AMM.BadConfig.selector);
        mm.configure(id, cfg);

        cfg = mm.defaults();
        cfg.depthWindow = mm.MAX_WINDOW() + 1;
        vm.expectRevert(AMM.BadConfig.selector);
        mm.configure(id, cfg);
    }

    // anybody may start a session. nothing happens unless the rules say so
    function test_runningItAgainRightAwayDoesNothing() public {
        _quiet(3);
        _run();
        vm.prank(address(0xBEEF));
        vm.expectRevert(AMM.NothingToDo.selector);
        c.run(id, "");
    }

    // the depth walk against sums done by hand. spans two bitmap words (they meet at tick 0), then several
    function test_depthWalkMatchesHandSums() public {
        (uint256 b0, uint256 a0) = mm.depth(1200);
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(120, 240, 1e21, 0), "");
        (uint256 b1, uint256 a1) = mm.depth(1200);
        assertApproxEqAbs(a1 - a0, 1e21 / 10, 2, "120 of 1200 ticks above");
        assertEq(b1, b0, "nothing changed below");

        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-600, -300, 1e21, 0), "");
        (uint256 b2, uint256 a2) = mm.depth(1200);
        assertApproxEqAbs(b2 - b1, 1e21 / 4, 2, "300 of 1200 ticks below");
        assertEq(a2, a1);

        // 40200 ticks is 670 spacings: three bitmap words each way
        (uint256 bf, uint256 af) = mm.depth(40_200);
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-36_000, -31_980, 1e21, 0), "");
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(31_980, 36_000, 1e21, 0), "");
        (uint256 bg, uint256 ag) = mm.depth(40_200);
        assertApproxEqAbs(bg - bf, 1e21 / 10, 2, "4020 of 40200 below");
        assertApproxEqAbs(ag - af, 1e21 / 10, 2, "4020 of 40200 above");
    }

    // the same from a price that is in the middle of a spacing, and from one sitting right on a used tick
    function test_depthWalkFromOddPrices() public {
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-600, -300, 1e21, 0), "");
        _swapToTick(-37);
        (uint256 b,) = mm.depth(1200);
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-600, -300, -1e21, 0), "");
        (uint256 without,) = mm.depth(1200);
        assertApproxEqAbs(b - without, 1e21 / 4, 2);

        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-600, -300, 1e21, 0), "");
        _swapToTick(-300);
        int24 t = _tick();
        (uint256 on_,) = mm.depth(1200);
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-600, -300, -1e21, 0), "");
        (uint256 off_,) = mm.depth(1200);
        // from tick t the range still covers t down to -600
        uint256 span = t >= -300 ? 300 : uint256(int256(t + 600));
        assertApproxEqAbs(on_ - off_, (1e21 * span) / 1200, 1e18);
    }

    // random markets. whatever happens, the ONLY reasons a run may fail are the strategys own two. never a canary
    // limit (too big, leaked, overspent, too many ranges, pool deviation)
    /// forge-config: default.fuzz.runs = 40
    function testFuzz_randomMarket_neverBreaksACanaryRule(uint256 seed) public {
        uint256 ran;
        for (uint256 i; i < 40; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            int24 step = int24(int256(r % 181)) - 90;
            if ((r >> 32) % 17 == 0) step = step >= 0 ? step + 320 : step - 320; // now and then a jump
            _move(step, 1 minutes + ((r >> 64) % 20 minutes));
            if ((r >> 96) % 5 == 0) {
                // leave the pool a bit off the feed
                _swapToTick(_tick() + int24(int256((r >> 128) % 121)) - 60);
            }
            try c.run(id, "") {
                ++ran;
                if (c.getSleeve(id).ranges.length != 0) _assertOrdersDontCrossTheFeed();
            } catch (bytes memory why) {
                _mustBeOurs(why);
            }
            if (i % 13 == 12) {
                _syncOracle();
                _poke(); // scoring in between resizes the sleeve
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
        mm.sample(id);
    }

    function _quiet(uint256 n) internal {
        for (uint256 i; i < n; ++i) {
            _wait(10 minutes);
        }
    }

    // the market moves: pool and feed together, then time passes and a keeper samples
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

    function _abs(int24 x) internal pure returns (int24) {
        return x < 0 ? -x : x;
    }

    function _mustBeOurs(bytes memory why) internal pure {
        bytes4 sel = bytes4(why);
        if (sel != AMM.NothingToDo.selector && sel != AMM.PoolAway.selector) {
            assembly {
                revert(add(why, 32), mload(why))
            }
        }
    }

    function _sawSwap() internal returns (bool) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 sig = keccak256("Quoted(uint32,uint8,int24,int24,int24,int32,bool)");
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != sig) continue;
            (,,,,, bool swapped) = abi.decode(logs[i].data, (uint8, int24, int24, int24, int32, bool));
            if (swapped) return true;
        }
        return false;
    }

    // ranges entirely on one side: sells start above the feed, buys end at or below it
    function _assertOrdersDontCrossTheFeed() internal view {
        Sleeve memory s = c.getSleeve(id);
        int24 t = _tick();
        int24 f = _feed();
        for (uint256 i; i < s.ranges.length; ++i) {
            if (s.ranges[i].lo > t) assertGt(s.ranges[i].lo, f, "a sell below the feed");
            if (s.ranges[i].hi <= t) assertLe(s.ranges[i].hi, f, "a buy above the feed");
        }
    }

    function _orderGaps() internal view returns (int24 bidGap, int24 askGap) {
        Sleeve memory s = c.getSleeve(id);
        int24 t = _tick();
        bidGap = askGap = type(int24).max;
        for (uint256 i; i < s.ranges.length; ++i) {
            if (s.ranges[i].lo > t && s.ranges[i].lo - t < askGap) askGap = s.ranges[i].lo - t;
            if (s.ranges[i].hi <= t && t - s.ranges[i].hi < bidGap) bidGap = t - s.ranges[i].hi;
        }
    }

    // ---------------------------------------------------------------- the picture

    function _show(string memory title) internal view {
        Sleeve memory s = c.getSleeve(id);
        AMM.State memory q = mm.state(id);
        int24 t = _tick();
        string[3] memory names = ["calm", "defensive", "out"];
        console2.log("");
        console2.log(string.concat("== ", title));
        console2.log(string.concat(
            "   ", names[uint256(q.regime)], " | typical move ", vm.toString(mm.sigma(id)), " ticks | half width ",
            vm.toString(int256(q.half)), " | lean ", vm.toString(int256(q.lean)), " bps | centre ",
            vm.toString(int256(q.centre - _feed())), " from feed"
        ));
        if (s.ranges.length == 0) console2.log("   nothing in the pool");
        // lowest first
        uint256 n = s.ranges.length;
        for (uint256 i; i < n; ++i) {
            for (uint256 j = i + 1; j < n; ++j) {
                if (s.ranges[j].lo < s.ranges[i].lo) (s.ranges[i], s.ranges[j]) = (s.ranges[j], s.ranges[i]);
            }
        }
        for (uint256 i; i < n; ++i) {
            Range memory r = s.ranges[i];
            (uint256 v,) = Score.valueAtR(r.L, TickMath.getSqrtPriceAtTick(r.lo), TickMath.getSqrtPriceAtTick(r.hi), oracle.p());
            string memory kind = r.lo > t ? "SELL order " : (r.hi <= t ? "BUY order  " : "layer      ");
            console2.log(string.concat(
                "   ", kind, "ticks ", vm.toString(int256(r.lo - t)), " to ", vm.toString(int256(r.hi - t)),
                " from price | value ", _dec(v)
            ));
        }
        console2.log(string.concat("   idle ", _dec(c.sleeveValue(id) > _inRanges(s) ? c.sleeveValue(id) - _inRanges(s) : 0)));
    }

    function _inRanges(Sleeve memory s) internal view returns (uint256 total) {
        for (uint256 i; i < s.ranges.length; ++i) {
            Range memory r = s.ranges[i];
            (uint256 v,) = Score.valueAtR(r.L, TickMath.getSqrtPriceAtTick(r.lo), TickMath.getSqrtPriceAtTick(r.hi), oracle.p());
            total += v;
        }
    }

    function _dec(uint256 v) internal pure returns (string memory) {
        uint256 frac = (v % 1e18) / 1e15;
        string memory f = vm.toString(frac);
        if (frac < 10) f = string.concat("00", f);
        else if (frac < 100) f = string.concat("0", f);
        return string.concat(vm.toString(v / 1e18), ".", f);
    }
}
