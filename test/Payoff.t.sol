// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import {PayoffShares, IRoundFeed} from "../src/periphery/wrappers/PayoffShares.sol";
import {PairShares} from "../src/periphery/wrappers/PairShares.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";
import {TestVault} from "./helpers/TestVault.sol";

// an ETH / USD feed with round history, like chainlink's
contract RoundFeed is IRoundFeed {
    struct R {
        int256 answer;
        uint256 at;
    }

    mapping(uint80 => R) public rounds;
    uint80 public latest;

    function push(int256 usd, uint256 at) external returns (uint80) {
        rounds[++latest] = R(usd * 1e8, at);
        return latest;
    }

    function getRoundData(uint80 id) public view returns (uint80, int256, uint256, uint256, uint80) {
        require(rounds[id].at != 0, "no round");
        return (id, rounds[id].answer, rounds[id].at, rounds[id].at, id);
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return getRoundData(latest);
    }
}

contract PayoffTest is Fixture {
    uint32 id;
    RoundFeed usd;
    uint256 expiry;
    address writer = address(0x3317E);

    function setUp() public override {
        super.setUp();
        id = _open();
        usd = new RoundFeed();
        usd.push(2000, vm.getBlockTimestamp());
        expiry = vm.getBlockTimestamp() + 7 days;
        _fundUser(writer);
    }

    // ---------------------------------------------------------------- shapes
    function _pts(uint256 n, uint256[4] memory p, uint256[4] memory v)
        internal
        pure
        returns (uint256[] memory a, uint256[] memory b)
    {
        a = new uint256[](n);
        b = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            a[i] = p[i] * 1e8;
            b[i] = v[i] * 1e16; // given in percent
        }
    }

    function _series(uint256 n, uint256[4] memory p, uint256[4] memory v) internal returns (PayoffShares s) {
        (uint256[] memory a, uint256[] memory b) = _pts(n, p, v);
        s = new PayoffShares(address(t0), address(t1), usd, writer, expiry, a, b);
        vm.prank(writer);
        t0.approve(address(s), type(uint256).max);
    }

    function _callSpread() internal returns (PayoffShares) {
        return _series(2, [uint256(2000), 2400, 0, 0], [uint256(0), 100, 0, 0]);
    }

    function _quote(PayoffShares s, uint256 collateral, uint256 ask) internal {
        vm.startPrank(writer);
        s.addCollateral(collateral);
        s.setAsk(ask);
        vm.stopPrank();
    }

    function _settleAt(PayoffShares s, int256 price) internal {
        usd.push(1234, expiry - 10); // the last round before
        vm.warp(expiry + 100);
        uint80 r = usd.push(price, expiry + 50);
        s.settle(r);
    }

    function _at(PayoffShares s, uint256 price) internal view returns (uint256) {
        return s.payoutAt(price * 1e8) / 1e16; // percent
    }

    function test_theShapes() public {
        PayoffShares c_ = _callSpread();
        assertEq(_at(c_, 1000), 0);
        assertEq(_at(c_, 2000), 0);
        assertEq(_at(c_, 2100), 25);
        assertEq(_at(c_, 2400), 100);
        assertEq(_at(c_, 9000), 100);
        PayoffShares put = _series(2, [uint256(1600), 2000, 0, 0], [uint256(100), 0, 0, 0]);
        assertEq(_at(put, 1000), 100);
        assertEq(_at(put, 1700), 75);
        assertEq(_at(put, 2500), 0);
        PayoffShares move = _series(3, [uint256(1600), 2000, 2400, 0], [uint256(100), 0, 100, 0]);
        assertEq(_at(move, 1600), 100);
        assertEq(_at(move, 2000), 0);
        assertEq(_at(move, 2200), 50);
        PayoffShares future_ = _series(2, [uint256(1400), 2600, 0, 0], [uint256(0), 100, 0, 0]);
        assertEq(_at(future_, 2000), 50); // fair entry is half a unit
        assertEq(_at(future_, 2300), 75);
        PayoffShares condor = _series(4, [uint256(1600), 1800, 2200, 2400], [uint256(0), 100, 100, 0]);
        assertEq(_at(condor, 2000), 100);
        assertEq(_at(condor, 1700), 50);
        assertEq(_at(condor, 3000), 0);
    }

    function test_badShapesAreRefused() public {
        (uint256[] memory a, uint256[] memory b) = _pts(2, [uint256(2000), 2000, 0, 0], [uint256(0), 100, 0, 0]);
        vm.expectRevert(PayoffShares.BadShape.selector);
        new PayoffShares(address(t0), address(t1), usd, writer, expiry, a, b);
        (a, b) = _pts(2, [uint256(2000), 2400, 0, 0], [uint256(0), 101, 0, 0]);
        vm.expectRevert(PayoffShares.BadShape.selector);
        new PayoffShares(address(t0), address(t1), usd, writer, expiry, a, b);
        (a, b) = _pts(1, [uint256(2000), 0, 0, 0], [uint256(0), 0, 0, 0]);
        vm.expectRevert(PayoffShares.BadShape.selector);
        new PayoffShares(address(t0), address(t1), usd, writer, expiry, a, b);
    }

    // ---------------------------------------------------------------- backing and settlement
    function test_theSellerCantTakeWhatBacksAShare() public {
        PayoffShares s = _callSpread();
        _quote(s, 100e18, 0.2e18);
        s0Approve(s);
        s.join(10e18, 0, address(this)); // 10 dollars at 0.2 = 50 shares
        assertEq(s.balanceOf(address(this)), 50e18);
        vm.startPrank(writer);
        vm.expectRevert();
        s.takeCollateral(50e18 + 1);
        s.takeCollateral(50e18); // the unsold half is theirs
        vm.stopPrank();
        assertEq(t0.balanceOf(address(s)), 50e18); // one unit behind every share
    }

    function s0Approve(PayoffShares s) internal {
        t0.approve(address(s), type(uint256).max);
    }

    function test_onlyTheFirstRoundAfterExpiryCounts() public {
        PayoffShares s = _callSpread();
        uint80 early = usd.push(2100, expiry - 100);
        uint80 first = usd.push(2200, expiry + 20);
        uint80 later = usd.push(9000, expiry + 500);
        vm.warp(expiry - 1);
        vm.expectRevert(PayoffShares.TooEarly.selector);
        s.settle(first);
        vm.warp(expiry + 600);
        vm.expectRevert(PayoffShares.WrongRound.selector);
        s.settle(early);
        vm.expectRevert(PayoffShares.WrongRound.selector);
        s.settle(later); // cant shop for a better price
        vm.expectRevert(PayoffShares.TooEarly.selector);
        s.settleLate();
        s.settle(first);
        assertEq(s.settlePayout(), 0.5e18);
        vm.expectRevert(PayoffShares.AlreadySettled.selector);
        s.settle(first);
    }

    function test_ifTheRoundCantBeProvedItSettlesLate() public {
        PayoffShares s = _callSpread();
        usd.push(2400, expiry - 100);
        vm.warp(expiry + 7 days);
        s.settleLate();
        assertEq(s.settlePayout(), 1e18);
    }

    function test_noRedeemBeforeAndNoSaleAtTheEnd() public {
        PayoffShares s = _callSpread();
        _quote(s, 100e18, 0.2e18);
        s0Approve(s);
        s.join(1e18, 0, address(this));
        vm.expectRevert(PayoffShares.TooEarly.selector);
        s.redeem(1e18, address(this), address(this));
        vm.warp(expiry - 30 minutes);
        vm.expectRevert(PayoffShares.Closed.selector);
        s.join(1e18, 0, address(this));
    }

    // whatever is bought and wherever the price ends, everyone gets paid and nothing is left over but dust
    function testFuzz_alwaysFullyBacked(uint256 a, uint256 b, uint256 ask, uint256 price, uint256 shape) public {
        PayoffShares s = _series(
            3,
            [uint256(1500), 2000, 2500, 0],
            [bound(shape, 0, 100), bound(shape >> 40, 0, 100), bound(shape >> 80, 0, 100), 0]
        );
        ask = bound(ask, 1e15, 1e18);
        _quote(s, 100e18, ask);
        address other = address(0x07E2);
        _fundUser(other);
        uint256 w0 = t0.balanceOf(writer) + 100e18;
        s0Approve(s);
        vm.prank(other);
        t0.approve(address(s), type(uint256).max);
        s.join(bound(a, 1e6, 30e18), 0, address(this));
        vm.prank(other);
        try s.join(bound(b, 1e6, 200e18), 0, other) {} catch {} // may be sold out
        uint256 sold = s.totalSupply();
        assertEq(t0.balanceOf(address(s)), 100e18, "collateral moved by selling");
        assertLe(sold, 100e18);

        _settleAt(s, int256(bound(price, 1, 1_000_000)));
        // the seller takes theirs FIRST, buyers must still be paid in full
        uint256 mine = s.free();
        vm.prank(writer);
        s.takeCollateral(mine);
        uint256 owedMe = (s.balanceOf(address(this)) * s.settlePayout()) / 1e18;
        uint256 before = t0.balanceOf(address(this));
        s.redeem(s.balanceOf(address(this)), address(this), address(this));
        assertEq(t0.balanceOf(address(this)) - before, owedMe);
        uint256 left = s.balanceOf(other);
        if (left != 0) {
            vm.prank(other);
            s.redeem(left, other, other);
        }
        assertLe(t0.balanceOf(address(s)), 3, "money left behind");
        w0;
    }

    // ---------------------------------------------------------------- inside canary
    function _approved(PayoffShares s, uint256 ask) internal {
        _quote(s, 1000e18, ask);
        c.allowReceipt(address(s), true);
    }

    function _buy(PayoffShares s) internal returns (uint256 premium) {
        premium = c.getSleeve(id).idle0 / 4;
        c.lend(id, address(s), premium, 0, (premium * 1e18) / s.ask() - 10);
    }

    function test_aSleeveBuysAnOptionAndCantUnwindEarly() public {
        PayoffShares s = _callSpread();
        _approved(s, 0.2e18);
        uint256 premium = _buy(s);
        Outside memory o = c.getOutside(id);
        assertApproxEqAbs(o.cost0, premium, 10);
        assertEq(o.cost1, 0);
        assertApproxEqAbs(o.shares, premium * 5, 10);
        uint256 w = c.getSleeve(id).W;
        vm.expectRevert(PayoffShares.TooEarly.selector);
        c.redeemOutside(id, o.shares);
        assertEq(c.getSleeve(id).W, w);
        assertEq(c.getOutside(id).shares, o.shares); // nothing happened
        _assertSolvent();
    }

    function test_theSellerRaisingThePriceIsRefusedByMinShares() public {
        PayoffShares s = _callSpread();
        _approved(s, 0.2e18);
        uint256 premium = c.getSleeve(id).idle0 / 4;
        vm.prank(writer);
        s.setAsk(0.9e18);
        vm.expectRevert(CanaryBase.Slippage.selector);
        c.lend(id, address(s), premium, 0, premium * 4);
    }

    function test_anOptionThatPaysGivesTheSurplusToTheBook() public {
        PayoffShares s = _callSpread();
        _approved(s, 0.2e18);
        uint256 premium = _buy(s);
        uint256 idle = c.getSleeve(id).idle0;
        uint256 cash = c.getBook(0).cash0;
        _settleAt(s, 3000); // full payout: five times the premium
        _syncOracle();
        c.redeemOutside(id, c.getOutside(id).shares);
        assertApproxEqAbs(c.getSleeve(id).idle0, idle + premium, 100);
        assertApproxEqAbs(c.getBook(0).cash0 - cash, premium * 4, 100);
        assertEq(c.getSleeve(id).W, WAD);
        _assertSolvent();
    }

    function test_anOptionThatExpiresWorthlessIsALoss() public {
        PayoffShares s = _callSpread();
        _approved(s, 0.2e18);
        uint256 premium = _buy(s);
        _settleAt(s, 1500);
        _syncOracle();
        c.redeemOutside(id, c.getOutside(id).shares);
        assertLt(c.getSleeve(id).W, WAD);
        console2.log("wealth after a premium expired worthless (1e18 = untouched):", c.getSleeve(id).W);
        assertApproxEqAbs(uint256(-c.getSleeve(id).cumG), premium, 100);
        _assertSolvent();
    }

    function test_leaveJoinAndCloseWhileTheOptionIsOpen() public {
        PayoffShares s = _callSpread();
        _approved(s, 0.2e18);
        _buy(s);
        address bob = address(0xB0B);
        _fundUser(bob);
        Outside memory o = c.getOutside(id);
        uint256 units = c.getBook(0).units / 5;
        // a newcomer buys the same series for themselves and brings it
        vm.startPrank(bob);
        t0.approve(address(s), type(uint256).max);
        s.join(100e18, 0, bob);
        s.approve(HOOK, type(uint256).max);
        c.deposit(0, units, type(uint128).max, type(uint128).max, bob);
        uint256 had = s.balanceOf(bob);
        c.exit(0, units, bob);
        vm.stopPrank();
        assertGt(s.balanceOf(bob), had);
        _assertSolvent();

        c.close(id);
        uint256 parkedNow = c.parked(0, address(s));
        assertGt(parkedNow, 0);
        assertLe(parkedNow, o.shares + 10);
        vm.expectRevert(PayoffShares.TooEarly.selector);
        c.redeemParked(0, address(s), parkedNow);

        _settleAt(s, 2200);
        vm.prank(address(0x5A11));
        c.redeemParked(0, address(s), parkedNow);
        assertEq(c.parked(0, address(s)), 0);
        _assertSolvent();
    }

    // ---------------------------------------------------------------- slots come back
    function test_aSeriesNobodyHoldsCanBeRetired() public {
        PayoffShares s = _callSpread();
        _approved(s, 0.2e18);
        _buy(s);
        vm.expectRevert(CanaryBase.StillHeld.selector);
        c.retireReceipt(address(s));
        c.close(id); // now parked
        vm.expectRevert(CanaryBase.StillHeld.selector);
        c.retireReceipt(address(s));
        _settleAt(s, 2200);
        c.redeemParked(0, address(s), c.parked(0, address(s)));
        vm.prank(address(0xE71));
        vm.expectRevert(CanaryBase.NotAdmin.selector);
        c.retireReceipt(address(s));
        c.retireReceipt(address(s));
        assertEq(c.receiptList().length, 0);
        assertEq(c.receiptSide(address(s)), 0);
    }

    function test_aStrayShareCantBlockRetiring_andSlotsAreReused() public {
        TestVault first = new TestVault(t0);
        c.allowReceipt(address(first), true);
        while (c.receiptList().length < MAX_RECEIPTS) c.allowReceipt(address(new TestVault(t0)), true);
        TestVault extra = new TestVault(t0);
        vm.expectRevert(CanaryBase.TooMany.selector);
        c.allowReceipt(address(extra), true);
        t0.approve(address(first), 1e18);
        first.deposit(1e18, HOOK); // somebody sends the hook a share it owes to nobody
        c.retireReceipt(address(first));
        c.allowReceipt(address(extra), true);
        assertEq(c.receiptList().length, MAX_RECEIPTS);
    }
}
