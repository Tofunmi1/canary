// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Vm} from "forge-std/Vm.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {Pool} from "v4-core/libraries/Pool.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {CanaryHook} from "../src/CanaryHook.sol";
import {ICanary} from "../src/interfaces/ICanary.sol";
import {ICanaryStrategy} from "../src/interfaces/ICanaryStrategy.sol";
import {Fixture} from "./Fixture.sol";

contract SmallRebalance is ICanaryStrategy {
    ICanary immutable canary;

    constructor(ICanary c) {
        canary = c;
    }

    function onSession(uint32, address, bytes calldata) external {
        require(msg.sender == address(canary));
        canary.swap(true, -1e17, TickMath.MIN_SQRT_PRICE + 1);
    }
}

contract SwapFrameTest is Fixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    struct Measurement {
        bool zeroForOne;
        uint160 priceBefore;
        uint160 priceAfter;
        int24 tickBefore;
        int24 tickAfter;
        uint128 liquidityBefore;
        uint256 feeGrowthDelta;
    }

    struct Snapshot {
        uint160 price;
        int24 tick;
        uint128 liquidity;
        uint256 growth;
    }

    function test_measuresConsecutiveSwapsAcrossATickInBothDirections() public {
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-60, 60, 2e21, 0), "");
        Measurement memory down = _checkSwap(true, 6e19);
        assertLt(down.tickAfter, -60);
        Measurement memory up = _checkSwap(false, 7e19);
        assertGt(up.tickAfter, -60);
        assertEq(up.tickBefore, down.tickAfter);
        assertLt(up.liquidityBefore, down.liquidityBefore);
    }

    function test_measuresInLiveFeeMode() public {
        hook.requestLive();
        vm.warp(vm.getBlockTimestamp() + 1 days);
        hook.activateLive();
        oracle.set(TickMath.getSqrtPriceAtTick(120));
        _checkSwap(false, 1e19);
        assertEq(hook.shadowVol(), 0);
    }

    function test_revertedSwapLeavesNoFrameForTheNextSwap() public {
        vm.expectRevert(abi.encodeWithSelector(Pool.PriceLimitAlreadyExceeded.selector, SQRT_1, SQRT_1));
        swapRouter.swap(key, IPoolManager.SwapParams(true, -1e19, SQRT_1), PoolSwapTest.TestSettings(false, false), "");
        _checkSwap(true, 1e19);
    }

    function test_doesNotMeasureOtherPoolsUsingTheHook() public {
        PoolKey memory other = key;
        other.fee = 3000;
        manager.initialize(other, SQRT_1);
        lpRouter.modifyLiquidity(other, IPoolManager.ModifyLiquidityParams(-120, 120, 1e22, 0), "");

        vm.recordLogs();
        swapRouter.swap(
            other,
            IPoolManager.SwapParams(true, -1e19, TickMath.MIN_SQRT_PRICE + 1),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) assertFalse(_isMeasurement(logs[i]));
        _checkSwap(true, 1e19);
    }

    function test_measurementEndsBeforeTheAutomaticSleeveTrade() public {
        uint32 id = _open();
        SmallRebalance strategy = new SmallRebalance(c);
        c.setStrategy(id, address(strategy));
        c.allowAuto(address(strategy), true);
        c.setAuto(id, 60, 1 hours);

        Snapshot memory start = _snapshot(true);
        vm.recordLogs();
        _swap(true, 4e19);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        (Measurement memory report, uint256 frameIndex) = _onlyMeasurement(logs);
        uint256 swaps;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(manager) || logs[i].topics[0] != IPoolManager.Swap.selector) continue;
            if (++swaps == 1) {
                assertLt(i, frameIndex);
                (,, uint160 price,, int24 tick,) = abi.decode(logs[i].data, (int128, int128, uint160, uint128, int24, uint24));
                assertEq(report.priceAfter, price);
                assertEq(report.tickAfter, tick);
            } else {
                assertGt(i, frameIndex);
                assertEq(logs[i].topics[2], bytes32(uint256(uint160(HOOK))));
            }
        }
        assertEq(swaps, 2);
        assertGt(report.feeGrowthDelta, 0);
        assertLt(report.feeGrowthDelta, _snapshot(true).growth - start.growth);
    }

    function _checkSwap(bool zeroForOne, uint256 amount) private returns (Measurement memory report) {
        Snapshot memory start = _snapshot(zeroForOne);
        vm.recordLogs();
        _swap(zeroForOne, amount);
        (report,) = _onlyMeasurement(vm.getRecordedLogs());
        Snapshot memory end = _snapshot(zeroForOne);

        assertEq(report.zeroForOne, zeroForOne);
        assertEq(report.priceBefore, start.price);
        assertEq(report.tickBefore, start.tick);
        assertEq(report.liquidityBefore, start.liquidity);
        assertEq(report.priceAfter, end.price);
        assertEq(report.tickAfter, end.tick);
        assertEq(report.feeGrowthDelta, end.growth - start.growth);
        assertGt(report.feeGrowthDelta, 0);
    }

    function _snapshot(bool zeroForOne) private view returns (Snapshot memory s) {
        PoolId id = key.toId();
        (s.price, s.tick,,) = manager.getSlot0(id);
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(id);
        s.growth = zeroForOne ? g0 : g1;
        s.liquidity = manager.getLiquidity(id);
    }

    function _onlyMeasurement(Vm.Log[] memory logs) private view returns (Measurement memory report, uint256 index) {
        uint256 count;
        for (uint256 i; i < logs.length; ++i) {
            if (!_isMeasurement(logs[i])) continue;
            ++count;
            assertEq(logs[i].topics[1], PoolId.unwrap(key.toId()));
            report = abi.decode(logs[i].data, (Measurement));
            index = i;
        }
        assertEq(count, 1);
    }

    function _isMeasurement(Vm.Log memory log) private pure returns (bool) {
        return log.emitter == HOOK && log.topics.length != 0 && log.topics[0] == CanaryHook.SwapMeasured.selector;
    }
}
