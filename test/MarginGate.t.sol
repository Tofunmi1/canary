// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {Fixture} from "./Fixture.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {LogicSleeves} from "../src/LogicSleeves.sol";
import "../src/lib/Types.sol";

// the admission rule on a real pool with real fee growth and real swaps. nothing here hands the hook a number: the
// tests move the market and the hook measures what the pool's own books say.
//
// what this fixture cannot do is make a genuinely calm pool. it is 20m of full range liquidity with a handful of tiny
// swaps, so one tick of price quantisation is most of the variance while the fee is spread over the whole 20m, and
// the measured s^2 lands in the tens. that is the right arithmetic on a venue with no volume, which is what a volatile
// pair with a fee tier that cannot pay is. the calibration against a pool that does pay (USDC/USDT reads 0.25) lives
// in research/peg/onchain.py. so the tests below check the mechanism at two settings of the stop, not the level of a
// made up pool.
//
// note on time: this repo builds with via-ir, and the optimiser hoists `block.timestamp` out of a loop, so a loop that
// reads it after vm.warp keeps the old value. every warp below is computed from an explicit counter instead.
abstract contract MarginGateBase is Fixture {
    function stop() internal pure virtual returns (uint256);

    function _cfg() internal pure override returns (Config memory c) {
        c = Fixture._cfg();
        c.marginMaxS2 = stop();
        c.marginBar = 1 hours;
        c.baseFee = 100; // 1bp, the fee tier the stable evidence came from
        c.capFee = 100;
    }

    function s2() internal view returns (uint256 v, uint256 bars) {
        return LogicSleeves(address(hook)).marginS2();
    }

    // n empty bars after one bar of trading. the hook samples itself on the first swap of a bar, so an empty bar needs
    // an explicit observe(): the same internal function a swap would reach
    function seed(uint256 n, uint256 size) internal {
        uint256 t0 = block.timestamp;
        _volume(4, size);
        LogicSleeves(address(hook)).observe();
        for (uint256 i = 1; i <= n; ++i) {
            vm.warp(t0 + i * 1 hours);
            LogicSleeves(address(hook)).observe();
        }
    }
}

contract MarginGateTest is MarginGateBase {
    function stop() internal pure override returns (uint256) {
        return 1e18; // s = 1, the paper's line
    }

    // ---- no reading is not permission

    function test_noWindowRefusesEverySleeve() public {
        _boot();
        (, uint256 bars) = s2();
        assertEq(bars, 0, "nothing sampled yet");
        vm.expectRevert(abi.encodeWithSelector(LogicSleeves.NoMargin.selector, 0, 4));
        c.openSleeve(0, address(batch), 4.7e18, MIN_BOND);
    }

    function test_threeBarsIsStillNotEnough() public {
        _boot();
        seed(2, 1e15);
        (, uint256 bars) = s2();
        assertEq(bars, 3, "three samples, two intervals");
        _syncOracle();
        vm.expectRevert(abi.encodeWithSelector(LogicSleeves.NoMargin.selector, 3, 4));
        c.openSleeve(0, address(batch), 4.7e18, MIN_BOND);
    }

    function test_poolReadsAboveTheLine() public {
        _boot();
        seed(6, 1e15);
        (uint256 v, uint256 bars) = s2();
        assertEq(bars, 7);
        assertGt(v, 1e18, "a venue this thin is past the margin");
        _syncOracle();
        vm.expectRevert(abi.encodeWithSelector(LogicSleeves.TooVolatile.selector, v, 1e18));
        c.openSleeve(0, address(batch), 4.7e18, MIN_BOND);
    }

    // ---- the window is bounded: the oldest bar leaves as the newest arrives

    function test_windowStopsAtEightBars() public {
        _boot();
        seed(20, 1e15);
        (, uint256 bars) = s2();
        assertEq(bars, 8, "eight samples, a two day window at one hour a bar");
    }

    // ---- a bar is one sample: poking inside the bar does not add one

    function test_oneSamplePerBar() public {
        uint256 t0 = block.timestamp;
        LogicSleeves(address(hook)).observe();
        vm.warp(t0 + 59 minutes);
        LogicSleeves(address(hook)).observe();
        (, uint256 bars) = s2();
        assertEq(bars, 1, "still inside the first bar");
        vm.warp(t0 + 1 hours);
        LogicSleeves(address(hook)).observe();
        (, bars) = s2();
        assertEq(bars, 2, "the next bar is a new sample");
    }
}

// the same pool, stop set above its reading: the comparison, not the pool, is what this checks
contract MarginGateLooseTest is MarginGateBase {
    function stop() internal pure override returns (uint256) {
        return 100e18;
    }

    function test_poolBelowTheStopIsAdmitted() public {
        _boot();
        seed(6, 1e15);
        (uint256 v, uint256 bars) = s2();
        assertEq(bars, 7);
        assertGt(v, 1e18, "still the same reading");
        assertLt(v, 100e18, "and under the stop this deployment was built with");
        _syncOracle();
        uint32 id = c.openSleeve(0, address(batch), 4.7e18, MIN_BOND);
        assertGt(id, 0, "the sleeve opened");
    }
}

// a pool whose price walks one way every bar: quantisation cannot explain this one
contract MarginGateWalkTest is MarginGateBase {
    function stop() internal pure override returns (uint256) {
        return 1e18;
    }

    function test_walkingPoolIsRefused() public {
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-887220, 887220, -int256(1e22), 0), "");
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-887220, 887220, 1e15, 0), "");
        _boot();
        uint256 t0 = block.timestamp;
        LogicSleeves(address(hook)).observe();
        for (uint256 i = 1; i <= 6; ++i) {
            vm.warp(t0 + i * 1 hours);
            _swap(true, 8e16);
            _syncOracle();
            LogicSleeves(address(hook)).observe();
        }
        (uint256 v, uint256 bars) = s2();
        assertEq(bars, 7);
        assertGt(v, 1e18, "the margin is above one: no width pays");
        vm.expectRevert(abi.encodeWithSelector(LogicSleeves.TooVolatile.selector, v, 1e18));
        c.openSleeve(0, address(batch), 4.7e18, MIN_BOND);
    }
}
