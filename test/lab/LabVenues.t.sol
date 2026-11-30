// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {LabTok, LabFeed} from "./base/LabTok.sol";
import {LabVenue} from "./venues/LabVenue.sol";
import {LabLend} from "./venues/LabLend.sol";
import {LabPerp} from "./venues/LabPerp.sol";

// every expected number here is worked out by hand in the comment, not read back from the code
contract LabVenuesTest is Test {
    uint160 constant P1 = 79228162514264337593543950336; // price 1
    uint160 constant P4 = P1 * 2; // price 4
    uint160 constant P_QUARTER = P1 / 2; // price 0.25
    uint256 constant YEAR = 365 days;

    LabTok t0;
    LabTok t1;
    LabFeed feed;
    LabLend lend;
    LabPerp perp;

    function setUp() public {
        t0 = new LabTok();
        t1 = new LabTok();
        feed = new LabFeed();
        feed.set(P1);
        lend = new LabLend(feed, t0, t1);
        perp = new LabPerp(feed, t0, t1);
        address[2] memory v = [address(lend), address(perp)];
        for (uint256 i; i < 2; ++i) {
            feed.allow(v[i]);
            t0.mint(v[i], 1e24);
            t1.mint(v[i], 1e24);
            LabVenue(v[i]).open(address(this));
            t0.approve(v[i], type(uint256).max);
            t1.approve(v[i], type(uint256).max);
        }
        t0.mint(address(this), 10_000e18);
        t1.mint(address(this), 10_000e18);
    }

    // ================================================================ lending
    function test_lend_borrowLimitIsEightyPercent() public {
        lend.supplyCollateral(false, 1000e18);
        lend.borrow(true, 800e18); // exactly 80% at price 1
        vm.expectRevert(LabVenue.Unhealthy.selector);
        lend.borrow(true, 1e18);
        vm.expectRevert(LabVenue.Unhealthy.selector);
        lend.withdrawCollateral(false, 1e18);
        assertEq(t0.balanceOf(address(this)), 10_800e18);
        assertEq(lend.equity(), 1000e18 - 800e18);
    }

    function test_lend_interestForAYear() public {
        lend.setRates([uint256(1000), 1000], [uint256(400), 400], 10_000); // 10% borrow, 4% supply
        lend.supplyCollateral(false, 1000e18);
        lend.borrow(true, 100e18);
        lend.lend(false, 200e18);
        lend.step(YEAR); // one step, so simple interest: 100 -> 110, 200 -> 208
        assertEq(lend.debt(0), 110e18);
        assertEq(lend.lent(1), 208e18);
        assertEq(lend.equity(), 1000e18 + 208e18 - 110e18);
    }

    function test_lend_liquidationTakesDebtPlusPenalty() public {
        lend.supplyCollateral(false, 1000e18);
        lend.borrow(true, 500e18);
        feed.set(P_QUARTER * 0 + P4); // debt now worth 2000 against 1000 of collateral
        lend.step(0);
        assertEq(lend.liquidations(), 1);
        assertEq(lend.debt(0), 0);
        assertEq(lend.coll(1), 0); // 2000 * 1.05 is more than there is: everything goes, nothing more
        assertEq(lend.equity(), 0);
    }

    function test_lend_partialLiquidationLeavesTheRest() public {
        lend.supplyCollateral(false, 1000e18);
        lend.borrow(true, 800e18);
        feed.set(uint160((uint256(P1) * 1005) / 1000)); // price 1.010025: owed 808.02 > 800 limit
        lend.step(0);
        assertEq(lend.liquidations(), 1);
        // keeps 1000 - 808.02 * 1.05 = 151.579
        assertApproxEqAbs(lend.coll(1), 151.579e18, 1e12);
    }

    // two different lines: how far you may borrow, and where you are closed out
    function test_lend_borrowLimitAndLiquidationLineDiffer() public {
        lend.setRisk([uint256(8000), 7500], [uint256(8300), 7800], 500);
        lend.supplyCollateral(false, 1000e18); // token1 collateral: borrow to 750, closed past 780
        vm.expectRevert(LabVenue.Unhealthy.selector);
        lend.borrow(true, 751e18);
        lend.borrow(true, 750e18);
        feed.set(uint160((uint256(P1) * 1018) / 1000)); // owed 777: over the limit, under the line
        lend.step(0);
        assertEq(lend.liquidations(), 0);
        feed.set(uint160((uint256(P1) * 1021) / 1000)); // owed 781.8
        lend.step(0);
        assertEq(lend.liquidations(), 1);
    }

    function test_lend_healthUsesTheOracleNotTheTruePrice() public {
        lend.supplyCollateral(false, 1000e18);
        lend.borrow(true, 700e18);
        feed.setTruth(P4); // truth moved, the venue's oracle did not
        lend.step(0);
        assertEq(lend.liquidations(), 0);
        assertEq(lend.equity(), 1000e18 - 2800e18); // the lab still measures at the truth
    }

    function test_lend_stuckMoneyStaysStuck() public {
        lend.lend(true, 100e18);
        lend.setRates([uint256(500), 500], [uint256(300), 300], 2500);
        assertEq(lend.redeem(true, 100e18), 25e18);
        lend.setRates([uint256(500), 500], [uint256(300), 300], 0);
        assertEq(lend.redeem(true, 100e18), 0);
        assertEq(lend.equity(), 75e18);
    }

    function test_lend_repayNeverTakesMoreThanOwed() public {
        lend.supplyCollateral(false, 100e18);
        lend.borrow(true, 10e18);
        uint256 before = t0.balanceOf(address(this));
        assertEq(lend.repay(true, 1000e18), 10e18);
        assertEq(before - t0.balanceOf(address(this)), 10e18);
    }

    // ================================================================ perp
    function test_perp_pnlAndFee() public {
        perp.configure(0, 0);
        perp.deposit(100e18);
        perp.trade(100e18); // long 100 at 1. fee 0.05% of 100 = 0.05
        assertEq(perp.equity(), 99.95e18);
        feed.set(uint160((uint256(P1) * 11) / 10)); // price 1.21: +21
        assertApproxEqAbs(perp.equity(), 120.95e18, 10);
        perp.trade(-100e18); // fee 0.05% of 121 = 0.0605
        assertEq(perp.size(), 0);
        assertApproxEqAbs(perp.margin(), 120.8895e18, 10);
    }

    function test_perp_shortGainsWhenPriceFalls() public {
        perp.configure(0, 0);
        perp.deposit(100e18);
        perp.trade(-100e18);
        feed.set(P_QUARTER); // -75 on 100 sold: +75
        assertApproxEqAbs(perp.equity(), 100e18 - 0.05e18 + 75e18, 10);
    }

    function test_perp_fundingForAYear() public {
        perp.configure(1000, 0); // longs pay 10% a year
        perp.deposit(100e18);
        perp.trade(200e18);
        perp.step(YEAR); // pays 20
        assertApproxEqAbs(perp.equity(), 100e18 - 0.1e18 - 20e18, 10);
        perp.trade(-400e18); // now short 200: receives
        int256 before = perp.equity();
        perp.step(YEAR);
        assertApproxEqAbs(perp.equity() - before, 20e18, 10);
    }

    function test_perp_tenTimesIsTheMost() public {
        perp.configure(0, 0);
        perp.deposit(100e18);
        vm.expectRevert(LabVenue.Unhealthy.selector);
        perp.trade(1001e18);
        perp.trade(990e18);
        vm.expectRevert(LabVenue.Unhealthy.selector);
        perp.withdraw(10e18);
    }

    function test_perp_liquidationBelowFivePercent() public {
        perp.configure(0, 0);
        perp.deposit(100e18);
        perp.trade(900e18);
        feed.set(uint160((uint256(P1) * 97) / 100)); // price 0.9409: loses 53, equity 46.5 > 5% of 847 = 42.3
        perp.step(0);
        assertEq(perp.liquidations(), 0);
        feed.set(uint160((uint256(P1) * 966) / 1000)); // 0.933156: loses 60.2, equity 39.4 < 42.0
        perp.step(0);
        assertEq(perp.liquidations(), 1);
        assertEq(perp.size(), 0);
        assertEq(perp.equity(), 0);
    }

    function test_perp_delayedOrderFillsAtTheLaterPrice() public {
        perp.configure(0, 2);
        perp.deposit(100e18);
        perp.trade(100e18);
        assertEq(perp.size(), 0);
        assertEq(perp.pending(), 100e18);
        perp.step(0);
        assertEq(perp.size(), 0);
        feed.set(uint160((uint256(P1) * 11) / 10)); // 1.21
        perp.step(0);
        assertEq(perp.size(), 100e18);
        assertApproxEqAbs(perp.equity(), 100e18 - 0.0605e18, 10); // bought at 1.21, not 1
    }

    // a delay must not be a way around the margin rule
    function test_perp_delayedOrderStillNeedsMargin() public {
        perp.configure(0, 1);
        perp.deposit(1e18);
        perp.trade(100_000e18);
        perp.step(0);
        assertEq(perp.size(), 0, "filled with no margin");
        assertEq(perp.margin(), 1e18, "and charged for it");
        assertEq(perp.rejected(), 1);
    }

    // short of margin you may always make the position SMALLER
    function test_perp_canAlwaysReduce() public {
        perp.configure(0, 0);
        perp.deposit(100e18);
        perp.trade(900e18);
        feed.set(uint160((uint256(P1) * 98) / 100)); // equity ~64, needs 86 initial: under, but above maintenance 43
        perp.trade(-100e18);
        assertEq(perp.size(), 800e18);
    }
}
