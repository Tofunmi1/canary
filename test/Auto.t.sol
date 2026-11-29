// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import {ICanaryStrategy} from "../src/interfaces/ICanaryStrategy.sol";
import {GenericStrategy} from "../src/periphery/GenericStrategy.sol";
import {StrategyPresets as P} from "../script/lib/StrategyPresets.sol";
import {Liq} from "../src/lib/Liq.sol";
import "../src/lib/Types.sol";
import {Fixture, Tok} from "./Fixture.sol";

// moves one range to wherever the price is now. as simple as a strategy that does something gets
contract Mover is ICanaryStrategy {
    Fixture.Ctx ctx;
    address public lastCaller;
    uint256 public runs;

    constructor(Fixture.Ctx memory c_) {
        ctx = c_;
    }

    function onSession(uint32 id, address caller, bytes calldata) public virtual {
        require(msg.sender == address(ctx.c));
        lastCaller = caller;
        ++runs;
        Sleeve memory s = ctx.c.getSleeve(id);
        for (uint256 i; i < s.ranges.length; ++i) {
            ctx.c.lp(s.ranges[i].lo, s.ranges[i].hi, -int256(uint256(s.ranges[i].L)));
        }
        PoolKey memory k = PoolKey(ctx.c0, ctx.c1, 0x800000, 60, IHooks(address(ctx.c)));
        (uint160 p, int24 t) = _slot0(k);
        int24 mid = (t / 60) * 60;
        (int256 a0, int256 a1) = ctx.c.inventory();
        uint128 L = Liq.forAmounts(
            p, TickMath.getSqrtPriceAtTick(mid - 600), TickMath.getSqrtPriceAtTick(mid + 600), uint256(a0) / 2, uint256(a1) / 2
        );
        ctx.c.lp(mid - 600, mid + 600, int256(uint256(L)));
    }

    function _slot0(PoolKey memory k) internal view returns (uint160 p, int24 t) {
        bytes32 slot = keccak256(abi.encodePacked(PoolIdLibrary.toId(k), uint256(6)));
        bytes32 v = ctx.m.extsload(slot);
        p = uint160(uint256(v));
        t = int24(uint24(uint256(v) >> 160));
    }
}

// everything that could go wrong inside somebody elses swap, one mode each. approved on purpose: the question is
// what happens when review misses it
contract Menace is Mover {
    uint8 public mode;
    address public victim; // the router in the middle of its swap

    constructor(Fixture.Ctx memory c_, address victim_) Mover(c_) {
        victim = victim_;
    }

    function set(uint8 m) external {
        mode = m;
    }

    function aim(address v) external {
        victim = v;
    }

    function onSession(uint32 id, address caller, bytes calldata d) public override {
        if (mode == 4) {
            // leave a payment half open and do nothing else. (if the run also traded, the hook's own settling would
            // clear it, which is harmless. the dangerous case is when there is nothing for us to settle)
            ctx.m.sync(ctx.c0);
            return;
        }
        super.onSession(id, caller, d); // a perfectly good run, and then:
        if (mode == 1) revert("broken");
        if (mode == 2) while (true) {} // eat all the gas
        if (mode == 3) ctx.m.take(ctx.c1, address(this), 1); // 1 wei and never pay it back
        if (mode == 5) {
            // push a gift into the swappers account: their settlement would no longer add up
            ctx.m.sync(ctx.c1);
            Tok(Currency.unwrap(ctx.c1)).transfer(address(ctx.m), 1);
            ctx.m.settleFor(victim);
        }
        if (mode == 6) ctx.m.mint(address(this), uint160(Currency.unwrap(ctx.c1)), 1);
        if (mode == 7) ctx.c.run(id, ""); // back in
        if (mode == 8) ctx.c.exit(0, 1, address(this));
        if (mode == 9) {
            assembly {
                revert(0, 400000) // a huge revert message, to be copied into the swap
            }
        }
        if (mode == 10) {
            // trade on the manager directly and walk away
            ctx.m.swap(
                PoolKey(ctx.c0, ctx.c1, 0x800000, 60, IHooks(address(ctx.c))),
                IPoolManager.SwapParams(true, -1e15, TickMath.MIN_SQRT_PRICE + 1),
                ""
            );
        }
    }
}

// a multi step trade: it already owes some token1 when it gets to our pool (here: borrowed for the length of the
// call). at the end it settles exactly what IT thinks it owes, like a router that tracks its own numbers
contract MidTradeRouter {
    IPoolManager immutable m;
    constructor(IPoolManager m_) { m = m_; }

    function sell0(PoolKey calldata k, uint256 amountIn) external {
        m.unlock(abi.encode(k, amountIn));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        (PoolKey memory k, uint256 a) = abi.decode(raw, (PoolKey, uint256));
        m.take(k.currency1, address(this), 1000); // owes 1000 from an earlier step
        BalanceDelta d = m.swap(k, IPoolManager.SwapParams(true, -int256(a), TickMath.MIN_SQRT_PRICE + 1), "");
        m.sync(k.currency0);
        Tok(Currency.unwrap(k.currency0)).transfer(address(m), a);
        m.settle();
        // it expects to be due: what the swap paid, less the 1000 it already holds
        m.take(k.currency1, address(this), uint128(d.amount1()) - 1000);
        return "";
    }
}

// pays BEFORE swapping: sync, send, swap, settle
contract PrepayRouter {
    IPoolManager immutable m;
    constructor(IPoolManager m_) { m = m_; }

    function sell0(PoolKey calldata k, uint256 amountIn) external {
        m.unlock(abi.encode(k, amountIn, msg.sender));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        (PoolKey memory k, uint256 a, address who) = abi.decode(raw, (PoolKey, uint256, address));
        m.sync(k.currency0);
        Tok(Currency.unwrap(k.currency0)).transferFrom(who, address(m), a);
        BalanceDelta d = m.swap(k, IPoolManager.SwapParams(true, -int256(a), TickMath.MIN_SQRT_PRICE + 1), "");
        m.settle();
        m.take(k.currency1, who, uint128(d.amount1()));
        return "";
    }
}

contract AutoTest is Fixture {
    using PoolIdLibrary for PoolKey;

    uint32 id;
    Mover mover;

    function setUp() public override {
        super.setUp();
        id = _open();
        mover = new Mover(Ctx(c, manager, key.currency0, key.currency1));
        c.setStrategy(id, address(mover));
        c.run(id, ""); // first position on
    }

    function _on(address strategy) internal {
        c.allowAuto(strategy, true);
        c.setAuto(id, 60, 1 hours);
    }

    // a swap big enough to move the pool past the trigger, still near enough to the feed
    function _moveSwap() internal {
        _syncOracle();
        _swap(true, 4e19);
    }

    function _ran() internal returns (uint256 tries, uint256 worked) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 sig = keccak256("AutoRan(uint32,bool)");
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != sig) continue;
            ++tries;
            if (abi.decode(logs[i].data, (bool))) ++worked;
        }
    }

    function _lastAt() internal view returns (uint40 t) {
        (,,, t) = c.autoRule(id);
    }

    // ---------------------------------------------------------------- when it runs
    function test_offUntilSwitchedOn() public {
        vm.recordLogs();
        _moveSwap();
        (uint256 tries,) = _ran();
        assertEq(tries, 0);
        assertEq(mover.runs(), 1);
        assertEq(c.autoCount(), 0);
    }

    function test_aSwapThatMovesThePriceRunsTheStrategy() public {
        _on(address(mover));
        Range memory before = c.getSleeve(id).ranges[0];
        vm.recordLogs();
        _moveSwap();
        (uint256 tries, uint256 worked) = _ran();
        assertEq(tries, 1);
        assertEq(worked, 1);
        assertEq(mover.runs(), 2);
        assertEq(mover.lastCaller(), HOOK); // a strategy can tell its automatic
        assertLt(c.getSleeve(id).ranges[0].lo, before.lo); // it followed the price down
        _assertSolvent();
    }

    function test_notForASmallMove() public {
        _on(address(mover));
        _syncOracle();
        _swap(true, 1e18);
        assertEq(mover.runs(), 1);
        assertEq(_lastAt(), 0);
    }

    function test_notAgainBeforeTheCooldown() public {
        _on(address(mover));
        _moveSwap();
        _moveSwap();
        assertEq(mover.runs(), 2);
        vm.warp(vm.getBlockTimestamp() + 1 hours);
        _syncOracle();
        _swap(true, 1e18); // the move is already there from the second swap
        assertEq(mover.runs(), 3);
    }

    function test_notAStrategyTheAdminDidntAllow() public {
        c.setAuto(id, 60, 1 hours);
        _moveSwap();
        assertEq(mover.runs(), 1);
        c.allowAuto(address(mover), true);
        _syncOracle();
        _swap(false, 1e15);
        assertEq(mover.runs(), 2);
        c.allowAuto(address(mover), false); // and taking it back stops it
        vm.warp(vm.getBlockTimestamp() + 2 hours);
        _moveSwap();
        assertEq(mover.runs(), 2);
    }

    function test_whoMayConfigure() public {
        vm.startPrank(address(0xE71));
        vm.expectRevert(CanaryBase.NotCurator.selector);
        c.setAuto(id, 60, 1 hours);
        vm.expectRevert(CanaryBase.NotAdmin.selector);
        c.allowAuto(address(mover), true);
        vm.stopPrank();
        vm.expectRevert(CanaryBase.BadRange.selector);
        c.setAuto(id, 60, 59);
        vm.expectRevert(CanaryBase.BadRange.selector);
        c.setAuto(id, -60, 1 hours);
    }

    function test_theInsideEntryIsNotReachableFromOutside() public {
        (bool ok,) = HOOK.call(abi.encodeWithSignature("autoRun(uint32,address)", id, address(this)));
        assertFalse(ok);
        vm.expectRevert(CanaryBase.NotManager.selector);
        hook.afterSwap(address(this), key, IPoolManager.SwapParams(true, -1, 0), BalanceDelta.wrap(0), "");
    }

    // with two rules on, each block belongs to one of them. neither can starve the other
    function test_sleevesTakeTurnsByBlock() public {
        Mover second = new Mover(Ctx(c, manager, key.currency0, key.currency1));
        uint32 id2 = c.openSleeve(0, address(second), 3e18, MIN_BOND);
        c.run(id2, "");
        _on(address(mover));
        c.allowAuto(address(second), true);
        c.setAuto(id2, 60, 1 hours);
        assertEq(c.autoCount(), 2);
        _syncOracle();
        _swap(true, 4e19); // both are due now. this block is somebody's turn
        vm.roll(vm.getBlockNumber() + 1);
        _swap(false, 1e15);
        assertEq(mover.runs(), 2, "first never got its turn");
        assertEq(second.runs(), 2, "second never got its turn");
        // switching one off leaves the other working
        c.setAuto(id, 0, 0);
        assertEq(c.autoCount(), 1);
        vm.warp(vm.getBlockTimestamp() + 2 hours);
        vm.roll(vm.getBlockNumber() + 1);
        _moveSwap();
        assertEq(second.runs(), 3);
        assertEq(mover.runs(), 2);
    }

    function test_closingASleeveSwitchesItOff() public {
        _on(address(mover));
        assertEq(c.autoCount(), 1);
        c.setAuto(id, 120, 2 hours); // changing it doesnt count twice
        assertEq(c.autoCount(), 1);
        c.close(id);
        assertEq(c.autoCount(), 0);
        _moveSwap();
        assertEq(mover.runs(), 1);
    }

    // ---------------------------------------------------------------- the swap always gets through
    function _menace(uint8 mode) internal {
        Menace m = new Menace(Ctx(c, manager, key.currency0, key.currency1), address(swapRouter));
        t0.mint(address(m), 1e18);
        t1.mint(address(m), 1e18);
        m.set(mode);
        c.setStrategy(id, address(m));
        _on(address(m));
        Range memory before = c.getSleeve(id).ranges[0];
        _syncOracle();
        uint256 had = t1.balanceOf(address(this));
        vm.recordLogs();
        _swap(true, 4e19); // would revert the test if the swap failed
        (uint256 tries, uint256 worked) = _ran();
        assertEq(tries, 1, "didnt even try");
        assertEq(worked, 0, "a bad run was accepted");
        assertGt(t1.balanceOf(address(this)), had, "the trader wasnt paid");
        // nothing of the run is left
        Range memory after_ = c.getSleeve(id).ranges[0];
        assertEq(after_.lo, before.lo);
        assertEq(after_.L, before.L);
        assertEq(m.runs(), 0);
        assertGt(_lastAt(), 0, "cooldown should still start");
        _assertSolvent();
        // the very next swap doesnt try again
        vm.recordLogs();
        _swap(false, 1e18);
        (tries,) = _ran();
        assertEq(tries, 0);
        // and the sleeve is not left locked or half open
        c.setStrategy(id, address(batch));
        _removeAll(id);
    }

    function test_menace_itReverts() public { _menace(1); }
    function test_menace_itEatsAllTheGas() public { _menace(2); }
    function test_menace_takesOneWeiAndKeepsIt() public { _menace(3); }
    function test_menace_leavesAPaymentHalfOpen() public { _menace(4); }
    function test_menace_giftsTheSwapperOneWei() public { _menace(5); }
    function test_menace_mintsItselfAClaim() public { _menace(6); }
    function test_menace_callsRunAgain() public { _menace(7); }
    function test_menace_callsExit() public { _menace(8); }
    function test_menace_hugeRevertMessage() public { _menace(9); }
    function test_menace_tradesAndWalksAway() public { _menace(10); }

    // the swapper already has a balance open with the manager, so a gift changes an amount without changing HOW MANY
    // are open. only looking at the swapper's own balances catches it, and without that their whole trade dies
    function test_menace_giftsASwapperWhoAlreadyHasABalance() public {
        MidTradeRouter r = new MidTradeRouter(manager);
        t0.mint(address(r), 1e21);
        Menace m = new Menace(Ctx(c, manager, key.currency0, key.currency1), address(r));
        t1.mint(address(m), 1e18);
        m.set(5);
        c.setStrategy(id, address(m));
        _on(address(m));
        _syncOracle();
        vm.recordLogs();
        r.sell0(key, 4e19); // would revert if the gift stayed
        (uint256 tries, uint256 worked) = _ran();
        assertEq(tries, 1);
        assertEq(worked, 0);
        _assertSolvent();
    }

    // the good run on its own does work, so the ten above fail for their own reason
    function test_menace_withNoModeIsAccepted() public {
        Menace m = new Menace(Ctx(c, manager, key.currency0, key.currency1), address(swapRouter));
        c.setStrategy(id, address(m));
        _on(address(m));
        _moveSwap();
        assertEq(m.runs(), 1);
    }

    // the usual session rules are the same ones: too far from the feed, nothing happens
    function test_sessionRulesStillApply() public {
        _on(address(mover));
        _syncOracle();
        _swap(true, 3e20); // pool ends far more than 1% from the feed
        assertEq(mover.runs(), 1);
        _assertSolvent();
    }

    function test_aBadFeedNeverStopsASwap() public {
        _on(address(mover));
        oracle.setBroken(true);
        _swap(true, 4e19);
        assertEq(mover.runs(), 1);
    }

    // ---------------------------------------------------------------- routers and gas limits
    function test_aRouterThatPaysFirstIsLeftAlone() public {
        _on(address(mover));
        PrepayRouter r = new PrepayRouter(manager);
        t0.approve(address(r), type(uint256).max);
        _syncOracle();
        vm.recordLogs();
        r.sell0(key, 4e19);
        (uint256 tries,) = _ran();
        assertEq(tries, 0);
        assertEq(_lastAt(), 0, "skipping must not use up the turn");
    }

    function test_withLittleGasTheSwapGoesAndTheTurnIsKept() public {
        _on(address(mover));
        _syncOracle();
        this.limitedSwap(600_000);
        assertEq(mover.runs(), 1);
        assertEq(_lastAt(), 0);
    }

    function limitedSwap(uint256 gasLimit) external {
        require(msg.sender == address(this));
        swapRouter.swap{gas: gasLimit}(
            key,
            IPoolManager.SwapParams(true, -4e19, TickMath.MIN_SQRT_PRICE + 1),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
    }

    // THE CATCH. wallets and routers estimate gas by looking for the LEAST that doesnt fail. a skipped run doesnt
    // fail, so the least is the one without the run. measured here so nobody has to guess
    function test_howMuchGasItTakesToActuallyRun() public {
        _on(address(mover));
        _syncOracle();
        uint256 swaps = _least(false);
        uint256 runs = _least(true);
        console2.log("least gas for the swap to succeed :", swaps);
        console2.log("least gas for the run to happen   :", runs);
        assertGt(runs, swaps + 500_000);
    }

    function _least(bool needRun) internal returns (uint256 hi) {
        uint256 lo = 50_000;
        hi = 3_000_000;
        while (hi - lo > 2_000) {
            uint256 mid = (lo + hi) / 2;
            uint256 snap = vm.snapshotState();
            bool ok;
            try this.limitedSwap(mid) {
                ok = !needRun || mover.runs() == 2;
            } catch {}
            vm.revertToState(snap);
            if (ok) hi = mid;
            else lo = mid;
        }
    }

    // ---------------------------------------------------------------- with the real general strategy
    function test_theGeneralStrategyRunsOnceTheFeedHasCaughtUp() public {
        GenericStrategy g = new GenericStrategy(c, manager, oracle, key.toId(), 60);
        c.setStrategy(id, address(g));
        g.configure(id, P.build(P.Family.Recentre));
        c.run(id, "");
        _on(address(g));
        int24 start = c.getSleeve(id).ranges[0].lo;
        uint256 workedAfter;
        for (uint256 i; i < 8 && workedAfter == 0; ++i) {
            vm.warp(vm.getBlockTimestamp() + 61 minutes);
            vm.recordLogs();
            _swap(true, 5e19); // ahead of the feed
            (, uint256 w) = _ran();
            if (w != 0) workedAfter = i + 1;
            _syncOracle(); // the feed catches up
            vm.warp(vm.getBlockTimestamp() + 61 minutes);
            _syncOracle();
            vm.recordLogs();
            _swap(true, 1e15); // any little swap
            (, w) = _ran();
            if (w != 0 && workedAfter == 0) workedAfter = i + 1;
        }
        assertGt(workedAfter, 0, "never ran by itself");
        assertLt(c.getSleeve(id).ranges[0].lo, start);
        _assertSolvent();
    }

    // ---------------------------------------------------------------- what it costs the swapper
    /// forge-config: default.isolate = true
    function test_gas() public {
        uint256 snap = vm.snapshotState();
        _syncOracle();
        _swap(true, 1e18);
        uint256 g = gasleft();
        _swap(true, 1e18);
        console2.log("swap, nothing switched on            :", g - gasleft());
        _on(address(mover));
        g = gasleft();
        _swap(true, 1e18);
        console2.log("swap, switched on, not due           :", g - gasleft());
        vm.revertToState(snap);
        _on(address(mover));
        _syncOracle();
        g = gasleft();
        _swap(true, 4e19);
        console2.log("swap that runs a one range move      :", g - gasleft());
        vm.revertToState(snap);
        Menace m = new Menace(Ctx(c, manager, key.currency0, key.currency1), address(swapRouter));
        m.set(1);
        c.setStrategy(id, address(m));
        _on(address(m));
        _syncOracle();
        g = gasleft();
        _swap(true, 4e19);
        console2.log("swap whose run fails at the very end :", g - gasleft());
    }
}
