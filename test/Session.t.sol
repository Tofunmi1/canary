// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {ICanaryStrategy} from "../src/interfaces/ICanaryStrategy.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import {BatchStrategy} from "../src/periphery/BatchStrategy.sol";
import "../src/lib/Types.sol";
import {Fixture, Tok} from "./Fixture.sol";

// a strategy that tries to cheat, one way per mode
contract Rogue is ICanaryStrategy {
    uint8 public mode;
    uint256 public x;
    Fixture.Ctx ctx;
    Bystander other;

    function init(Fixture.Ctx memory c_) external {
        ctx = c_;
        other = new Bystander(c_);
    }
    function set(uint8 m, uint256 v) external { mode = m; x = v; }

    function onSession(uint32 id, address, bytes calldata) external {
        require(msg.sender == address(ctx.c));
        if (mode == 1) {
            ctx.c.swap(true, -int256(x), TickMath.MIN_SQRT_PRICE + 1); // more than it owns
        } else if (mode == 2) {
            ctx.m.take(ctx.c1, address(this), x); // grab from the manager
        } else if (mode == 3) {
            ctx.m.sync(ctx.c1); // pay into the hook's account to look good
            Tok(Currency.unwrap(ctx.c1)).transfer(address(ctx.m), x);
            ctx.m.settleFor(address(ctx.c));
        } else if (mode == 4) {
            ctx.c.run(id, "");
        } else if (mode == 5) {
            ctx.c.poke();
        } else if (mode == 6) {
            ctx.c.exit(0, 1, address(this));
        } else if (mode == 7) {
            ctx.c.sleeveValue(id); // half finished numbers
        } else if (mode == 8) {
            ctx.c.bookNav(0);
        } else if (mode == 9) {
            other.poke(); // somebody else uses the primitives while OUR session is open
        } else if (mode == 10) {
            // push the pool myself, act on the sleeve at that price, then put it back so the end looks fine
            BalanceDelta a = ctx.m.swap(_key(), IPoolManager.SwapParams(true, -int256(x), TickMath.MIN_SQRT_PRICE + 1), "");
            ctx.c.lp(-600, 600, 0);
            BalanceDelta b =
                ctx.m.swap(_key(), IPoolManager.SwapParams(false, int256(-int256(a.amount0())), TickMath.MAX_SQRT_PRICE - 1), "");
            _square(ctx.c0, int256(a.amount0()) + b.amount0());
            _square(ctx.c1, int256(a.amount1()) + b.amount1());
        }
    }

    function _key() internal view returns (PoolKey memory) {
        return PoolKey(ctx.c0, ctx.c1, 0x800000, 60, IHooks(address(ctx.c)));
    }

    function _square(Currency cur, int256 d) internal {
        if (d > 0) ctx.m.take(cur, address(this), uint256(d));
        if (d < 0) {
            ctx.m.sync(cur);
            Tok(Currency.unwrap(cur)).transfer(address(ctx.m), uint256(-d));
            ctx.m.settle();
        }
    }
}

contract Bystander {
    Fixture.Ctx ctx;
    constructor(Fixture.Ctx memory c_) { ctx = c_; }
    function poke() external { ctx.c.lp(-600, 600, 0); }
}

contract SessionTest is Fixture {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint32 id;
    Rogue rogue;

    function setUp() public override {
        super.setUp();
        id = _open();
        _deploy(id, -600, 600);
        rogue = new Rogue();
        rogue.init(Ctx(c, manager, key.currency0, key.currency1));
        t0.mint(address(rogue), 1e24);
        t1.mint(address(rogue), 1e24);
    }

    function _rogue(uint8 m, uint256 v) internal {
        rogue.set(m, v);
        c.setStrategy(id, address(rogue));
    }

    // ---------------------------------------------------------------- what it can do
    function test_openLeavesIdleAndTheStrategyPutsItToWork() public view {
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges.length, 1);
        assertGt(s.ranges[0].L, 0);
        assertApproxEqRel(c.sleeveValue(id), 4.7e18, 1e15);
        _assertSolvent();
    }

    function test_severalRangesAndASwapInOneSession() public {
        _removeAll(id);
        BatchStrategy.Op[] memory ops = new BatchStrategy.Op[](3);
        ops[0] = _swapOp(true, -2e17, TickMath.getSqrtPriceAtTick(-90));
        ops[1] = _op(-300, 300, 2e19);
        ops[2] = _op(-900, -300, 2e19); // one sided, below the price
        c.run(id, abi.encode(ops));
        assertEq(c.getSleeve(id).ranges.length, 2);
        _assertSolvent();
    }

    function test_borrowingInsideASessionIsFineIfItEndsSquare() public {
        // add first with tokens it doesnt have yet, remove the old range afterwards: only the end counts
        Sleeve memory s = c.getSleeve(id);
        BatchStrategy.Op[] memory ops = new BatchStrategy.Op[](2);
        ops[0] = _op(-1200, 1200, int256(uint256(s.ranges[0].L) / 3));
        ops[1] = _op(-600, 600, -int256(uint256(s.ranges[0].L)));
        c.run(id, abi.encode(ops));
        _assertSolvent();
    }

    // ---------------------------------------------------------------- what it cant
    function test_cannotSpendMoreThanItOwns() public {
        _rogue(1, 1e19);
        vm.expectRevert(CanaryBase.Overspent.selector);
        c.run(id, "");
    }

    function test_cannotTakeFromTheManager() public {
        _rogue(2, 1e18);
        vm.expectRevert(bytes4(keccak256("CurrencyNotSettled()")));
        c.run(id, "");
    }

    function test_cannotBuyPerformanceWithSettleFor() public {
        _rogue(3, 1e17);
        vm.expectRevert(CanaryBase.ForeignDelta.selector);
        c.run(id, "");
    }

    function test_everyOtherDoorIsShutDuringASession() public {
        for (uint8 m = 4; m <= 6; ++m) {
            _rogue(m, 0);
            vm.expectRevert(CanaryBase.Locked.selector);
            c.run(id, "");
        }
        for (uint8 m = 7; m <= 8; ++m) {
            _rogue(m, 0);
            vm.expectRevert(CanaryBase.InSession.selector);
            c.run(id, "");
        }
    }

    function test_primitivesAreShutOutsideASession() public {
        vm.expectRevert(CanaryBase.NoSession.selector);
        c.lp(-600, 600, 1);
        vm.expectRevert(CanaryBase.NoSession.selector);
        c.swap(true, -1, TickMath.MIN_SQRT_PRICE + 1);
        vm.prank(address(batch));
        vm.expectRevert(CanaryBase.NoSession.selector);
        c.lp(-600, 600, 1);
        vm.expectRevert(CanaryBase.NoSession.selector);
        c.inventory();
    }

    function test_onlyTheSessionsStrategyMayUseTheCalls() public {
        _rogue(9, 0);
        vm.expectRevert(CanaryBase.NoSession.selector);
        c.run(id, "");
    }

    // the end of the session looks fine, so only the check on each call can catch this
    function test_everyCallIsHeldToThePriceBandNotJustTheEnd() public {
        _rogue(10, 1e20); // about 2% push
        vm.expectRevert(CanaryBase.Deviation.selector);
        c.run(id, "");
    }

    // a session that pulls the fees out must leave the sleeve worth the same: the fees stay in its score
    function test_collectingFeesDoesNotChangeWhatTheSleeveIsWorth() public {
        _volume(4, 2e19);
        _syncOracle();
        uint256 before = c.sleeveValue(id);
        c.run(id, abi.encode(_one(_op(-600, 600, 0))));
        Sleeve memory s = c.getSleeve(id);
        assertGt(s.credit0 + s.credit1, 0);
        assertApproxEqAbs(c.sleeveValue(id), before, 10);
        _assertSolvent();
    }

    function test_internalCallbacksAreNotRoutable() public {
        (bool ok,) = HOOK.call(abi.encodeWithSignature("onUnlock(uint8,bytes)", uint8(6), ""));
        assertFalse(ok);
        vm.expectRevert(CanaryBase.NotManager.selector);
        hook.unlockCallback("");
    }

    function test_batchOnlyListensToTheCurator() public {
        vm.prank(address(0xE7E));
        vm.expectRevert(BatchStrategy.NotCurator.selector);
        c.run(id, abi.encode(new BatchStrategy.Op[](0)));
        vm.expectRevert(BatchStrategy.NotHook.selector);
        batch.onSession(id, address(this), "");
    }

    function test_onlyTheCuratorPicksTheStrategy() public {
        vm.prank(address(0xE7E));
        vm.expectRevert(CanaryBase.NotCurator.selector);
        c.setStrategy(id, address(rogue));
    }

    function test_aSwapThatPushesThePoolTooFarIsRefused() public {
        _removeAll(id);
        // push the pool well past 1% with the whole of the sleeve's token0 in a shallow spot: use an outside push instead
        _swap(true, 2e20);
        vm.expectRevert(CanaryBase.NotNormal.selector); // 4% off the feed: not even normal
        c.run(id, abi.encode(new BatchStrategy.Op[](0)));
    }

    function test_sessionBandIsTighterThanTheModeBand() public {
        _swap(true, 8e19); // about 1.6% off: still Normal (tau 2%) but outside the 1% session band
        vm.expectRevert(CanaryBase.Deviation.selector);
        c.run(id, abi.encode(new BatchStrategy.Op[](0)));
    }

    // churn: swap there and back, paying the pool fee both times. it all comes out of ONE budget per epoch
    function test_lossBudgetIsSharedByEverySessionOfTheEpoch() public {
        _removeAll(id);
        BatchStrategy.Op[] memory ops = new BatchStrategy.Op[](2);
        ops[0] = _swapOp(true, -1e18, TickMath.getSqrtPriceAtTick(-90));
        ops[1] = _swapOp(false, -99e16, TickMath.getSqrtPriceAtTick(90));
        uint256 ran;
        bool leaked;
        for (uint256 i; i < 30; ++i) {
            try c.run(id, abi.encode(ops)) {
                ran++;
            } catch (bytes memory err) {
                leaked = bytes4(err) == CanaryBase.Leaked.selector;
                break;
            }
        }
        assertTrue(leaked, "no budget stop");
        assertGt(ran, 1); // a single round trip is allowed
        Sleeve memory s = c.getSleeve(id);
        assertLe(s.lossUsed, s.v0 / 100); // never past 1%, however many sessions
    }

    function test_positionsCannotExceedTheStressCap() public {
        c.fund(id, 5e18);
        _removeAll(id);
        Sleeve memory s = c.getSleeve(id);
        uint256 L = _liqFor(-60, 60, s.idle0, s.idle1); // very tight: big gap loss, small cap
        vm.expectPartialRevert(CanaryBase.OverCap.selector);
        c.run(id, abi.encode(_one(_op(-60, 60, int256(L)))));
    }

    function test_atMostSixRanges() public {
        _removeAll(id);
        BatchStrategy.Op[] memory ops = new BatchStrategy.Op[](7);
        for (int24 i; i < 7; ++i) ops[uint24(i)] = _op(-600 - i * 60, 600 + i * 60, 1e17);
        vm.expectRevert(CanaryBase.TooMany.selector);
        c.run(id, abi.encode(ops));
    }

    function test_runNeedsAGoodFeed() public {
        oracle.setBroken(true);
        vm.expectRevert(CanaryBase.NotNormal.selector);
        c.run(id, abi.encode(new BatchStrategy.Op[](0)));
    }
}
