// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

import {Vm} from "forge-std/Vm.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import {ICanaryTypes} from "../src/interfaces/ICanaryHook.sol";
import {Wealth} from "../src/lib/Wealth.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// pokes, the yardstick, stop/close/release, modes, the fee ladder
contract ScoringTest is Fixture {
    address bob = address(0xB0B);

    function _tight() internal returns (uint32 id) {
        id = _open();
        _deploy(id, -60, 60);
        _poke();
    }

    function _earn() internal returns (uint32 id) {
        id = _tight();
        _volume(6, 3e18);
        _poke();
    }

    // way off the price: earns nothing while the reserve earns
    function _bleed(uint32 id) internal {
        _move(id, 120, 720);
        _volume(24, 2e19);
        _syncOracle();
    }

    function _sum(bytes32 sig) internal returns (uint256 total) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == sig) total += abi.decode(logs[i].data, (uint256));
        }
    }

    // ---------------------------------------------------------------- the epoch
    function test_aNewSleeveSitsOutUntilTheFirstPoke() public {
        uint32 id = _open();
        _deploy(id, -60, 60);
        assertTrue(c.getSleeve(id).fresh);
        _volume(6, 3e18);
        _poke();
        Sleeve memory s = c.getSleeve(id);
        assertFalse(s.fresh);
        assertEq(s.W, WAD); // that first stretch was not scored
        assertGt(s.c, 0);
    }

    // joins while an epoch is already running: the yardstick covers time it wasnt there for, so no score yet
    function test_aSleeveThatJoinsMidEpochIsNotScoredForIt() public {
        _tight(); // an epoch is open
        uint32 late = c.openSleeve(0, address(batch), 3e18, MIN_BOND);
        _deploy(late, -60, 60);
        _volume(6, 3e18);
        _poke();
        assertEq(c.getSleeve(late).W, WAD);
        assertEq(c.getSleeve(late).cumG, 0); // nothing on the fee ledger either, in either direction
        assertFalse(c.getSleeve(late).fresh); // from here on it counts
        _volume(6, 3e18);
        _poke();
        assertTrue(c.getSleeve(late).W != WAD);
    }

    function test_theSpecRuleMovesWealth() public {
        uint32 id = _tight();
        uint256 cOpen = c.getSleeve(id).c;
        _volume(6, 3e18);
        vm.recordLogs();
        _poke();
        int256 x = _lastExcess(id);
        assertGt(x, 0);
        assertEq(c.getSleeve(id).W, Wealth.step(WAD, x, 5e15, cOpen, 50e18));
    }

    function test_theYardstickOpensAtTheFeedPrice() public {
        _tight();
        Bench memory b = c.getBench();
        assertEq(b.sqrtR, SQRT_1);
        assertEq(b.openedAt, vm.getBlockTimestamp());
        _assertSolvent();
    }

    function test_pokePacing() public {
        _tight();
        vm.expectRevert(CanaryBase.NotDue.selector);
        c.poke();
        vm.warp(vm.getBlockTimestamp() + 10 minutes); // no new round
        vm.expectRevert(CanaryBase.NotDue.selector);
        c.poke();
        _syncOracle();
        assertTrue(c.pokeDue());
        c.poke();
        assertEq(hook.epoch(), 2);
    }

    function test_thePokerIsPaidFromEveryBooksFees() public {
        _tight();
        _volume(4, 2e19);
        vm.warp(vm.getBlockTimestamp() + 10 minutes);
        _syncOracle();
        uint256 a = t0.balanceOf(bob) + t1.balanceOf(bob);
        vm.prank(bob);
        c.poke();
        assertGt(t0.balanceOf(bob) + t1.balanceOf(bob), a);
        assertEq(c.getBook(0).bank0 + c.getBook(0).bank1, 0);
        _assertSolvent();
    }

    // ---------------------------------------------------------------- stop, close, release
    function test_stopNeedsARealLoss() public {
        uint32 id = _tight();
        vm.expectRevert(CanaryBase.NotDue.selector);
        c.stop(id);
    }

    // a REAL loss past the clip: the price runs about 3% through a narrow range. (being 0.5% behind took only busy
    // narrow ranges while the score compared with an average of them. against full range it takes losing money)
    function _crash(uint32 id) internal {
        _move(id, -60, 120);
        swapRouter.swap(
            key,
            IPoolManager.SwapParams(false, -1e27, TickMath.getSqrtPriceAtTick(300)),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
        _syncOracle();
    }

    function test_stopTakesTheLossAndTheSleeveSitsOut() public {
        uint32 id = _tight();
        _crash(id);
        c.stop(id);
        Sleeve memory s = c.getSleeve(id);
        assertLt(s.W, WAD);
        assertTrue(s.fresh);
        vm.expectRevert(CanaryBase.NotDue.selector);
        c.stop(id); // same loss cannot be taken twice
    }

    // stopped mid epoch: it paid for that stretch already, the next poke must not charge it again
    function test_aStoppedSleeveIsNotScoredTwiceForTheSameEpoch() public {
        uint32 id = _tight();
        _crash(id);
        c.stop(id);
        Sleeve memory a = c.getSleeve(id);
        _volume(4, 2e19);
        _poke();
        Sleeve memory z = c.getSleeve(id);
        assertEq(z.W, a.W);
        assertEq(z.cumG, a.cumG);
    }

    function test_closingScoresTheUnfinishedEpochSoALossCannotBeDodged() public {
        uint32 id = _tight();
        _bleed(id);
        vm.recordLogs();
        c.close(id);
        assertLt(_lastExcess(id), 0);
        assertLt(c.getSleeve(id).W, WAD);
    }

    function test_closeWorksWithNoOracleAndThenScoresNothing() public {
        uint32 id = _tight();
        oracle.setBroken(true);
        c.close(id);
        Sleeve memory s = c.getSleeve(id);
        assertFalse(s.active);
        assertEq(s.W, WAD);
        assertEq(s.ranges.length, 0);
        assertEq(c.liveSleeves().length, 0);
        _assertSolvent();
    }

    function test_releaseCannotWipeTheEpoch() public {
        uint32 id = _tight();
        _removeAll(id);
        vm.expectRevert(CanaryBase.BadRange.selector);
        c.release(id, 10_000);
        c.release(id, 5000);
    }

    function test_releaseAndFundDoNotChangeTheScoreSoFar() public {
        uint32 id = _tight();
        _volume(6, 3e18);
        vm.warp(vm.getBlockTimestamp() + 10 minutes);
        _syncOracle();
        uint256 snap = vm.snapshotState();
        vm.recordLogs();
        c.poke();
        int256 plain = _lastExcess(id);

        vm.revertToState(snap);
        c.fund(id, 2e18);
        vm.recordLogs();
        c.poke();
        assertApproxEqAbs(_lastExcess(id), plain, 1e13);
    }

    function test_bondIsLockedForTheNoticeWindow() public {
        uint32 id = _tight();
        vm.expectRevert(CanaryBase.BondLocked.selector);
        c.withdrawBond(id);
        c.close(id);
        vm.expectRevert(CanaryBase.BondLocked.selector);
        c.withdrawBond(id);
        vm.warp(vm.getBlockTimestamp() + 1 days);
        uint256 a = t1.balanceOf(address(this));
        c.withdrawBond(id);
        assertEq(t1.balanceOf(address(this)) - a, MIN_BOND);
        assertEq(hook.bondTotal(), 0);
    }

    function test_onlyTheCuratorMoves() public {
        uint32 id = _tight();
        vm.startPrank(bob);
        vm.expectRevert(CanaryBase.NotCurator.selector);
        c.fund(id, 1e17);
        vm.expectRevert(CanaryBase.NotCurator.selector);
        c.release(id, 100);
        vm.expectRevert(CanaryBase.NotCurator.selector);
        c.close(id);
        vm.expectRevert(CanaryBase.NotCurator.selector);
        c.withdrawBond(id);
        vm.stopPrank();
    }

    function test_atMostFiveSleevesAtOnce() public {
        _boot();
        for (uint256 i; i < 5; ++i) c.openSleeve(0, address(batch), 1e18, MIN_BOND);
        vm.expectRevert(CanaryBase.TooMany.selector);
        c.openSleeve(0, address(batch), 1e18, MIN_BOND);
        c.close(1);
        assertEq(c.openSleeve(0, address(batch), 1e18, MIN_BOND), 6); // a new id, not the old one
    }

    // ---------------------------------------------------------------- modes
    function test_degradedKeepsLossesDropsGains() public {
        uint32 id = _tight();
        _volume(6, 3e18);
        vm.warp(vm.getBlockTimestamp() + 3 hours);
        oracle.setAt(SQRT_1, vm.getBlockTimestamp() - 2 hours - 1 minutes); // a new round, but already stale
        c.poke();
        assertEq(uint8(hook.mode()), uint8(ICanaryTypes.Mode.Degraded));
        assertEq(c.getSleeve(id).W, WAD);
    }

    function test_frozenPokeDoesNothingAndPositionsCanBePulled() public {
        uint32 id = _tight();
        vm.expectRevert(CanaryBase.NotDue.selector);
        c.deleverage(id); // feed is fine
        oracle.setBroken(true);
        c.poke();
        assertEq(hook.epoch(), 1);
        c.deleverage(id);
        assertEq(c.getSleeve(id).ranges.length, 0);
        _assertSolvent();
    }

    // ---------------------------------------------------------------- fees
    function test_gainMintsEscrowThatVestsToThatCurator() public {
        uint32 id = _earn();
        uint256 esc = c.getBook(0).escrow;
        assertGt(esc, 0);
        assertEq(c.pendingTranches(id), 1);
        assertEq(c.releaseVested(id), 0);
        vm.warp(vm.getBlockTimestamp() + 21 days + 1);
        uint256 a = hook.unitsOf(0, address(this));
        assertEq(c.releaseVested(id), esc);
        assertEq(hook.unitsOf(0, address(this)) - a, esc);
        assertEq(c.getBook(0).escrow, 0);
    }

    function test_drawdownBurnsWhatHasNotVested() public {
        uint32 id = _earn();
        uint256 esc = c.getBook(0).escrow;
        _bleed(id);
        _poke();
        assertLt(c.getBook(0).escrow, esc);
        assertEq(c.getBook(0).units, hook.unitsOf(0, address(this)) + c.getBook(0).escrow);
    }

    function test_drawdownSeizesWhatWasReleased() public {
        uint32 id = _earn();
        vm.warp(vm.getBlockTimestamp() + 21 days + 1);
        c.releaseVested(id);
        _syncOracle();
        _bleed(id);
        vm.recordLogs();
        _poke();
        assertGt(_sum(keccak256("FeeSeized(uint32,uint256)")), 0);
        assertEq(c.getBook(0).units, hook.unitsOf(0, address(this)) + c.getBook(0).escrow);
    }

    function test_whatWasTakenOutBecomesDebtAndCloseTakesItFromTheBond() public {
        _boot();
        _fundUser(bob);
        uint256 units = c.getBook(0).units;
        vm.prank(bob);
        c.deposit(0, units, type(uint128).max, type(uint128).max, bob);
        uint32 id = _earn();
        vm.warp(vm.getBlockTimestamp() + 21 days + 1);
        c.releaseVested(id);
        c.exit(0, hook.unitsOf(0, address(this)), address(this)); // curator takes everything out
        _syncOracle();
        _bleed(id);
        _poke();
        uint256 debt = c.getSleeve(id).debt;
        assertGt(debt, 0);
        uint256 cashBefore = c.getBook(0).cash1;
        c.close(id);
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.debt, 0);
        assertLt(s.bond, MIN_BOND);
        assertGe(c.getBook(0).cash1, cashBefore);
        _assertSolvent();
    }
}
