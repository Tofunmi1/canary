// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {TickMath} from "v4-core/libraries/TickMath.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// the longer limit: a sleeve that has fallen too far behind full range (price moves left in) gets no gains until its
// back. plus the per epoch part: beat the ranges AND make money with price moves out
abstract contract LongLimitBase is Fixture {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for *;

    function _moveTo(uint256 sqrtBpsUp) internal {
        (uint160 p,,,) = manager.getSlot0(key.toId());
        swapRouter.swap(
            key,
            IPoolManager.SwapParams(false, -int256(1e24), uint160((uint256(p) * (10_000 + sqrtBpsUp)) / 10_000)),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
    }

    function _wait(uint256 dt) internal {
        vm.warp(vm.getBlockTimestamp() + dt);
        _syncOracle();
        c.poke();
    }

    // open, leave it idle, start an epoch
    function _idle() internal returns (uint32 id) {
        id = _open();
        _poke();
    }

    function _sellAllToken0(uint32 id) internal {
        uint256 a = c.getSleeve(id).idle0;
        c.run(id, abi.encode(_one(_swapOp(true, -int256(a), TickMath.MIN_SQRT_PRICE + 1))));
    }

    // sells everything, token0 then goes up about 4%: the sleeve is now about 2% behind full range
    function _fallBehind() internal returns (uint32 id) {
        id = _idle();
        _sellAllToken0(id);
        _moveTo(200);
        _poke();
    }

    // back into both tokens on a narrow range, then trading that ends where it started: a really good period
    function _goodPeriod(uint32 id) internal returns (int256 x) {
        Sleeve memory s = c.getSleeve(id);
        c.run(id, abi.encode(_one(_swapOp(false, -int256(s.idle1 / 2), TickMath.MAX_SQRT_PRICE - 1))));
        int24 mid = (_tick() / 60) * 60;
        _deploy(id, mid - 60, mid + 120);
        _poke(); // pays for getting in
        _volume(8, 3e18);
        vm.recordLogs();
        _poke();
        x = _lastExcess(id);
    }

    function _allowed(uint32 id) internal view returns (bool) {
        Sleeve memory s = c.getSleeve(id);
        return s.lagSum >= -int256((uint256(2e16) * s.lagTime) / 365 days);
    }
}

contract LongLimitTest is LongLimitBase {
    function test_aGoodPeriodWhileFarBehindDoesNotCount() public {
        uint32 id = _fallBehind();
        assertLt(c.getSleeve(id).lagSum, -0.018e18);
        uint256 W = c.getSleeve(id).W;
        int256 x = _goodPeriod(id);
        assertEq(x, 0);
        assertLe(c.getSleeve(id).W, W);
        assertLe(c.getSleeve(id).cumG, 0);
    }

    function test_lossesStillCountWhileBehind() public {
        uint32 id = _fallBehind();
        _goodPeriod(id);
        uint256 W = c.getSleeve(id).W;
        _moveTo(200); // leaves the narrow range behind
        vm.recordLogs();
        _poke();
        assertLt(_lastExcess(id), 0);
        assertLt(c.getSleeve(id).W, W);
    }

    function test_whatFellBehindFadesWithTime() public {
        uint32 id = _fallBehind();
        int256 start = c.getSleeve(id).lagSum;
        for (uint256 i; i < 12; ++i) {
            _wait(5 days);
        }
        assertFalse(_allowed(id), "60 days on, still too far behind");
        for (uint256 i; i < 16; ++i) {
            _wait(5 days);
        }
        assertTrue(_allowed(id), "140 days on");
        assertGt(c.getSleeve(id).lagSum, start / 50);
    }

    // epochs are as long as pokes make them. what is left of an old loss has to depend on TIME, not on how many pokes
    function test_itCountsTimeNotEpochs() public {
        uint32 id = _fallBehind();
        uint256 snap = vm.snapshotState();
        for (uint256 i; i < 6; ++i) {
            _wait(5 days);
        }
        int256 few = c.getSleeve(id).lagSum;
        vm.revertToState(snap);
        for (uint256 i; i < 60; ++i) {
            _wait(12 hours);
        }
        assertApproxEqRel(c.getSleeve(id).lagSum, few, 0.1e18);
    }

    // holding two tokens through a price move makes the pool ranges lose. that is not winning
    function test_doingNothingWhileThePoolLosesEarnsNothing() public {
        uint32 id = _idle();
        _moveTo(200);
        vm.recordLogs();
        _poke();
        assertApproxEqAbs(_lastExcess(id), 0, 1e12);
        assertLe(c.getSleeve(id).cumG, 1e9);
    }

    function test_losingLessThanThePoolStillShrinks() public {
        uint32 id = _open();
        _deploy(id, -6000, 6000); // wider than most of the yardstick, so it loses less than it does
        _poke();
        _moveTo(200);
        vm.recordLogs();
        _poke();
        assertLt(_lastExcess(id), 0);
        assertLt(c.getSleeve(id).W, WAD);
        assertLe(c.getSleeve(id).cumG, 0);
    }

    function test_sellingBeforeAFallIsNotPaid() public {
        uint32 id = _idle();
        _sellAllToken0(id);
        (uint160 p,) = oracle.latest();
        swapRouter.swap(
            key,
            IPoolManager.SwapParams(true, -int256(1e24), uint160((uint256(p) * 9800) / 10_000)),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
        vm.recordLogs();
        _poke();
        assertLe(_lastExcess(id), 0);
        assertLe(c.getSleeve(id).cumG, 0);
    }
}

// the same actions with the limit switched off. this is what shows its the limit doing the blocking
contract LongLimitOffTest is LongLimitBase {
    function _cfg() internal pure override returns (Config memory cfg) {
        cfg = super._cfg();
        cfg.behindPerYear = type(uint256).max;
    }

    function test_theSameGoodPeriodCountsWithoutTheLimit() public {
        uint32 id = _fallBehind();
        int256 x = _goodPeriod(id);
        assertGt(x, 0);
    }
}
