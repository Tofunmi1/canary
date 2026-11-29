// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";
import {TestVault} from "./helpers/TestVault.sol";

contract VaultTest is Fixture {
    uint32 id;
    TestVault v1; // lends token1
    TestVault v0; // lends token0

    function setUp() public override {
        super.setUp();
        id = _open();
        v1 = new TestVault(t1);
        v0 = new TestVault(t0);
        c.allowReceipt(address(v1), true);
        c.allowReceipt(address(v0), true);
    }

    function _idle1() internal view returns (uint256) {
        return c.getSleeve(id).idle1;
    }

    // lend half of the sleeve's token1
    function _lendHalf() internal returns (uint256 a) {
        a = _idle1() / 2;
        c.lend(id, address(v1), 0, a, 0);
    }

    function _W() internal view returns (uint256) {
        return c.getSleeve(id).W;
    }

    // get past "fresh" so the sleeve is being scored
    function _start() internal {
        _poke();
    }

    // ---------------------------------------------------------------- lending
    function test_onlyTheAdminApprovesAndOnlyPoolTokenVaults() public {
        TestVault other = new TestVault(t1);
        vm.prank(address(0xE71));
        vm.expectRevert(CanaryBase.NotAdmin.selector);
        c.allowReceipt(address(other), true);
        TestVault wrong = new TestVault(new TokFactory().make());
        vm.expectRevert(CanaryBase.BadRange.selector);
        c.allowReceipt(address(wrong), true);
        c.allowReceipt(address(other), true);
        while (c.receiptList().length < MAX_RECEIPTS) c.allowReceipt(address(new TestVault(t0)), true);
        TestVault extra = new TestVault(t0);
        vm.expectRevert(CanaryBase.TooMany.selector);
        c.allowReceipt(address(extra), true);
        assertEq(c.receiptList().length, MAX_RECEIPTS);
    }

    function test_lendingMovesIdleIntoSharesAtCost() public {
        uint256 before = _idle1();
        uint256 nav = c.bookNav(0);
        uint256 a = _lendHalf();
        assertEq(_idle1(), before - a);
        Outside memory o = c.getOutside(id);
        assertEq(o.vault, address(v1));
        assertEq(o.cost1, a);
        assertEq(o.cost0, 0);
        assertEq(o.shares, v1.balanceOf(HOOK));
        assertApproxEqAbs(c.bookNav(0), nav - a, 10); // money outside is not counted as in hand
        assertEq(t1.allowance(HOOK, address(v1)), 0); // nothing left approved
        _assertSolvent();
    }

    function test_whatTheVaultSaysItsWorthDoesntMatter() public {
        _lendHalf();
        uint256 nav = c.bookNav(0);
        uint256 value = c.sleeveValue(id);
        v1.earn(1e21); // shares now "worth" a fortune
        assertEq(c.bookNav(0), nav);
        assertEq(c.sleeveValue(id), value);
    }

    function test_onlyTheCuratorOnlyOneVaultOnlyOpenOnes() public {
        vm.startPrank(address(0xE71));
        vm.expectRevert(CanaryBase.NotCurator.selector);
        c.lend(id, address(v1), 0, 1, 0);
        vm.expectRevert(CanaryBase.NotCurator.selector);
        c.redeemOutside(id, 1);
        vm.stopPrank();
        _lendHalf();
        vm.expectRevert(CanaryBase.BadRange.selector);
        c.lend(id, address(v0), 1e15, 0, 0); // one at a time
        c.allowReceipt(address(v1), false);
        vm.expectRevert(CanaryBase.BadRange.selector);
        c.lend(id, address(v1), 0, 1e15, 0); // no new money
        c.redeemOutside(id, c.getOutside(id).shares); // but out is always open
    }

    function test_cantLendWhatItDoesntHaveOrAlmostEverything() public {
        uint256 idle1 = _idle1();
        vm.expectRevert();
        c.lend(id, address(v1), 0, idle1 + 1, 0);
    }

    function test_vaultThatCheatsOnDepositIsRefused() public {
        v1.setBad(1); // takes the money, mints nothing
        uint256 half = _idle1() / 2;
        vm.expectRevert(CanaryBase.Slippage.selector);
        c.lend(id, address(v1), 0, half, 0);
        v1.setBad(2); // takes less than approved
        vm.expectRevert(CanaryBase.TransferFailed.selector);
        c.lend(id, address(v1), 0, half, 0);
    }

    function test_redeemTrustsBalancesNotTheReturnValue() public {
        uint256 a = _lendHalf();
        uint256 before = _idle1();
        v1.setBad(3); // says it paid ten times what it did
        c.redeemOutside(id, c.getOutside(id).shares);
        assertEq(_idle1(), before + a);
        _assertSolvent();
    }

    // ---------------------------------------------------------------- size limits
    function test_lendingDoesNotMakeRoomForMore() public {
        // fund to the limit
        uint256 step = 1e18;
        while (step > 1e12) {
            try c.fund(id, step) {} catch { step /= 2; }
        }
        _lendHalf();
        // what went out still counts: no room appeared
        vm.expectRevert();
        c.fund(id, 1e16);
        _assertSolvent();
    }

    function test_aBookCanOnlyHaveSoMuchOutside() public {
        // make the sleeve's slice of the book big enough to hit the 20% line first
        Config memory cfg = _cfg();
        cfg.w0 = 9e17;
        _redeploy(cfg);
        uint32 big = c.openSleeve(0, address(batch), c.bookNav(0) / 2, MIN_BOND);
        TestVault v = new TestVault(t1);
        c.allowReceipt(address(v), true);
        uint256 idle1 = c.getSleeve(big).idle1;
        vm.expectRevert(); // OverCap
        c.lend(big, address(v), 0, idle1, 0);
        c.lend(big, address(v), 0, c.bookNav(0) / 8, 0);
    }

    function _redeploy(Config memory cfg) internal {
        _deployHook(cfg);
        t0.approve(HOOK, type(uint256).max);
        t1.approve(HOOK, type(uint256).max);
        batch = new BatchStrategyAlias(c).self();
        _boot();
    }

    // ---------------------------------------------------------------- score
    function _narrowAndBusy() internal {
        _deploy(id, -120, 120);
        _syncOracle();
        _volume(20, 1e18);
        _syncOracle();
    }

    // a narrow range with some token1 left over, on BEFORE the epoch opens so its weight counts, then a busy market
    function _earningSetup() internal {
        Sleeve memory s = c.getSleeve(id);
        uint256 L = _liqFor(-120, 120, s.idle0, s.idle1 / 2);
        c.run(id, abi.encode(_one(_op(-120, 120, int256(L)))));
        _start();
    }

    function _busyWeek() internal {
        _syncOracle();
        _volume(20, 1e18);
        _syncOracle();
        _poke();
    }

    // the same good week, once with nothing outside and once with a little out
    function test_whileMoneyIsOutWealthCannotRise() public {
        _earningSetup();
        uint256 snap = vm.snapshotState();
        _busyWeek();
        assertGt(_W(), WAD, "the setup should earn on its own");

        vm.revertToState(snap);
        c.lend(id, address(v1), 0, _idle1() / 4, 0);
        _busyWeek();
        assertLe(_W(), WAD);
        assertEq(c.getBook(0).escrow, 0, "paid a fee with money outside");
    }

    function test_moneyOutAndBackAtCostIsNeitherGainNorLoss() public {
        _start();
        _lendHalf();
        c.redeemOutside(id, c.getOutside(id).shares);
        uint256 w = _W();
        _syncOracle();
        _poke();
        assertApproxEqAbs(_W(), w, w / 1000);
    }

    function test_whatTheVaultEarnsGoesToTheBookNotTheScore() public {
        _start();
        uint256 a = _lendHalf();
        v1.earn(v1.held()); // doubled
        uint256 idle = _idle1();
        uint256 cash = c.getBook(0).cash1;
        c.redeemOutside(id, c.getOutside(id).shares);
        assertEq(_idle1(), idle + a, "sleeve gets back what it put in");
        assertApproxEqAbs(c.getBook(0).cash1, cash + a, 2, "the rest is the book's");
        _syncOracle();
        _poke();
        assertLe(_W(), WAD + 1e12);
        _assertSolvent();
    }

    // this sleeve has NOTHING in the pool and is fresh: the two ways the first design let a loss go free
    function test_aShortfallIsChargedAtOnceWithNothingInThePool() public {
        _lendHalf();
        assertEq(c.getSleeve(id).ranges.length, 0);
        assertTrue(c.getSleeve(id).fresh);
        v1.lose(v1.held() / 10);
        c.redeemOutside(id, c.getOutside(id).shares);
        assertLt(_W(), WAD);
        assertLt(c.getSleeve(id).cumG, 0, "off the fee record too");
        _assertSolvent();
    }

    function test_theBiggerTheLoanTheBiggerTheHit() public {
        uint256 idle1 = _idle1();
        uint256 snap = vm.snapshotState();
        c.lend(id, address(v1), 0, idle1 / 20, 0);
        v1.lose(v1.held() / 10);
        c.redeemOutside(id, c.getOutside(id).shares);
        uint256 small = _W();
        vm.revertToState(snap);
        c.lend(id, address(v1), 0, idle1 / 2, 0);
        v1.lose(v1.held() / 10);
        c.redeemOutside(id, c.getOutside(id).shares);
        assertLt(_W(), small);
        assertLt(small, WAD);
    }

    // earned a fee, then lost in a vault: the next scoring claws the fee back
    function test_aVaultLossClawsBackEarlierFees() public {
        _earningSetup();
        _busyWeek();
        uint256 pending = c.getBook(0).escrow; // fee units still vesting. this is the only sleeve
        assertGt(pending, 0, "setup: should have earned a fee");
        uint256 idle1 = _idle1();
        c.lend(id, address(v1), 0, idle1 / 2, 0);
        v1.lose(v1.held() / 2);
        c.redeemOutside(id, c.getOutside(id).shares);
        _syncOracle();
        _poke();
        assertLt(c.getBook(0).escrow, pending);
    }

    // the same, but the curator closes while the sleeve is NOT due for scoring. only a mid epoch stop leaves a sleeve
    // with fees in that state: build up several good weeks, crash into a stop, then lose in the vault and close
    function test_closingAStoppedSleeveAfterAVaultLossStillClawsBack() public {
        _earningSetup();
        // enough of them that what was earned is more than the stop will take back
        for (uint256 i; i < 12; ++i) {
            vm.warp(vm.getBlockTimestamp() + 7 hours);
            _syncOracle();
            _volume(60, 1e18);
            _busyWeek();
        }
        // now it churns: trades back and forth, paying the fee each way, until it is far enough behind to be stopped
        bool stopped;
        for (uint256 i; i < 40 && !stopped; ++i) {
            _syncOracle();
            bool z = i % 2 == 0;
            uint256 have = z ? c.getSleeve(id).idle0 : c.getSleeve(id).idle1;
            try c.run(id, abi.encode(_one(_swapOp(z, -int256(have), z ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1)))) {}
            catch {}
            try c.stop(id) {
                stopped = true;
            } catch {}
        }
        assertTrue(stopped, "setup: couldnt force a stop");
        assertTrue(c.getSleeve(id).fresh);
        uint256 pending = c.getBook(0).escrow;
        assertGt(pending, 0, "setup: the stop took the whole fee");
        // lend whichever token the churn left it holding
        Sleeve memory s = c.getSleeve(id);
        TestVault v = s.idle1 > s.idle0 ? v1 : v0;
        c.lend(id, address(v), v == v0 ? s.idle0 / 2 : 0, v == v1 ? s.idle1 / 2 : 0, 0);
        v.lose(v.held() / 2);
        c.redeemOutside(id, c.getOutside(id).shares);
        assertEq(c.getBook(0).escrow, pending, "nothing is clawed until something scores or closes it");
        c.close(id);
        assertLt(c.getBook(0).escrow, pending);
        _assertSolvent();
    }

    // ---------------------------------------------------------------- depositors
    function _bob() internal returns (address bob) {
        bob = address(0xB0B);
        _fundUser(bob);
    }

    // the vault cant pay anything. leaving works anyway, and so does what comes after
    function test_exitHandsOverSharesEvenWhenTheVaultCantPay() public {
        address bob = _bob();
        uint256 u = c.getBook(0).units / 4;
        c.deposit(0, u, type(uint128).max, type(uint128).max, bob);
        _lendHalf();
        v1.setPaused(true);
        Outside memory o = c.getOutside(id);
        uint256 total = c.getBook(0).units;
        vm.prank(bob);
        c.exit(0, u, bob);
        assertEq(v1.balanceOf(bob), (o.shares * u) / total);
        Outside memory z = c.getOutside(id);
        assertEq(z.shares, o.shares - v1.balanceOf(bob));
        assertApproxEqAbs(z.cost1, o.cost1 - (o.cost1 * u) / total, 1);
        _assertSolvent();

        v1.setPaused(false);
        uint256 had = t1.balanceOf(bob);
        uint256 shares = v1.balanceOf(bob);
        vm.prank(bob);
        v1.redeem(shares, bob, bob); // on their own, no help needed
        assertGt(t1.balanceOf(bob), had);
    }

    // the vault takes no new money. a newcomer brings shares instead, and nobody already in is diluted
    function test_aNewcomerBringsSharesWhenTheVaultIsFull() public {
        _lendHalf();
        v1.setFull(true);
        address bob = _bob();
        uint256 total = c.getBook(0).units;
        Outside memory o = c.getOutside(id);
        vm.prank(bob);
        vm.expectRevert(); // has no shares
        c.deposit(0, total / 2, type(uint128).max, type(uint128).max, bob);

        // bob got shares somewhere else
        v1.setFull(false);
        vm.startPrank(bob);
        t1.approve(address(v1), type(uint256).max);
        v1.deposit(o.cost1, bob);
        v1.setFull(true);
        v1.approve(HOOK, type(uint256).max);
        c.deposit(0, total / 2, type(uint128).max, type(uint128).max, bob);
        vm.stopPrank();
        Outside memory z = c.getOutside(id);
        assertApproxEqAbs(z.shares, o.shares + o.shares / 2, 1);
        assertGe(z.shares * total, o.shares * (total + total / 2), "existing holders diluted");
        _assertSolvent();
    }

    // ---------------------------------------------------------------- closing
    function test_closingNeverWaitsForTheVault() public {
        _lendHalf();
        v1.setPaused(true);
        uint256 shares = c.getOutside(id).shares;
        c.close(id);
        assertEq(c.parked(0, address(v1)), shares);
        assertEq(c.getOutside(id).shares, 0);
        assertEq(c.liveSleeves().length, 0);
        _assertSolvent();

        // someone leaves: their part of the parked shares goes with them
        address bob = _bob();
        v1.setPaused(false);
        vm.startPrank(bob);
        t1.approve(address(v1), type(uint256).max);
        v1.deposit(shares * 2, bob);
        v1.approve(HOOK, type(uint256).max);
        uint256 u = c.getBook(0).units;
        c.deposit(0, u, type(uint128).max, type(uint128).max, bob); // pays for half of the parked ones too
        assertEq(c.parked(0, address(v1)), 2 * shares);
        uint256 had = v1.balanceOf(bob);
        c.exit(0, u, bob);
        assertEq(v1.balanceOf(bob), had + shares);
        vm.stopPrank();
        assertEq(c.parked(0, address(v1)), shares);

        // and anyone can bring the rest home once the vault pays
        uint256 cash = c.getBook(0).cash1;
        vm.prank(address(0x5A11));
        c.redeemParked(0, address(v1), shares);
        assertGt(c.getBook(0).cash1, cash);
        assertEq(c.parked(0, address(v1)), 0);
        _assertSolvent();
    }

    function test_closingWithMoneyOutGivesUpUnvestedFees() public {
        _earningSetup();
        _busyWeek();
        assertGt(c.getBook(0).escrow, 0, "setup: should have earned a fee");
        c.lend(id, address(v1), 0, _idle1() / 4, 0);
        c.close(id);
        assertEq(c.getBook(0).escrow, 0);
        _assertSolvent();
    }

    // a curator who never claims: the fee list grows a line a day. a clawback must still take exactly what hasnt
    // vested, and everything older must still be claimable (in pieces)
    function test_aLongUnclaimedHistory_clawbackTakesOnlyTheUnvested() public {
        _earningSetup();
        for (uint256 i; i < 40; ++i) {
            vm.warp(vm.getBlockTimestamp() + 25 hours);
            _syncOracle();
            _volume(30, 1e18);
            _busyWeek();
        }
        uint256 lines = c.pendingTranches(id);
        assertGt(lines, 25, "setup: not enough history");
        uint256 idle1 = _idle1();
        c.lend(id, address(v1), 0, idle1 / 4, 0);
        uint256 escrowBefore = c.getBook(0).escrow;
        uint256 g = gasleft();
        c.close(id); // money out: every unvested unit is forfeited
        console2.log("close with this many fee lines, gas:", lines, g - gasleft());
        uint256 left = c.getBook(0).escrow;
        assertLt(left, escrowBefore, "nothing was forfeited");
        assertGt(left, 0, "setup: nothing had vested");
        // all that is left has vested: claiming releases every unit of it
        uint256 got;
        for (uint256 i; i < 4; ++i) got += c.releaseVested(id);
        assertEq(got, left);
        assertEq(c.getBook(0).escrow, 0);
        _assertSolvent();
    }

    function test_emptyBookLeavesNothingBehind() public {
        _lendHalf();
        c.close(id);
        c.exit(0, c.getBook(0).units, address(this));
        assertEq(c.parked(0, address(v1)), 0);
        assertEq(v1.balanceOf(HOOK), 0);
    }

    // ---------------------------------------------------------------- bad feed
    function test_withABadFeedMoneyCanStillComeHomeButNotLeave() public {
        _lendHalf();
        oracle.setBroken(true);
        vm.expectRevert();
        c.lend(id, address(v1), 0, 1e12, 0);
        c.redeemOutside(id, c.getOutside(id).shares);
        assertEq(c.getOutside(id).shares, 0);
        _assertSolvent();
    }

    function test_aToken0VaultIsPricedAsToken0() public {
        uint256 a = c.getSleeve(id).idle0 / 2;
        c.lend(id, address(v0), a, 0, 0);
        v0.lose(v0.held() / 10);
        c.redeemOutside(id, c.getOutside(id).shares);
        assertApproxEqRel(uint256(-c.getSleeve(id).cumG), a / 10, 0.01e18); // price is 1 here
        _assertSolvent();
    }
}

import {BatchStrategy} from "../src/periphery/BatchStrategy.sol";
import {ICanary} from "../src/interfaces/ICanary.sol";
import {Tok} from "./Fixture.sol";

contract TokFactory {
    function make() external returns (Tok) {
        return new Tok();
    }
}

contract BatchStrategyAlias {
    BatchStrategy public self;

    constructor(ICanary c) {
        self = new BatchStrategy(c);
    }
}
