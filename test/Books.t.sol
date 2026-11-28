// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {CanaryBase} from "../src/CanaryBase.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

contract BooksTest is Fixture {
    address bob = address(0xB0B);

    function setUp() public override {
        super.setUp();
        _fundUser(bob);
    }

    function _bal(address who) internal view returns (uint256, uint256) {
        return (t0.balanceOf(who), t1.balanceOf(who));
    }

    function _dep(address who, uint8 book, uint256 units) internal returns (uint256, uint256) {
        vm.prank(who);
        return c.deposit(book, units, type(uint128).max, type(uint128).max, who);
    }

    function _exit(address who, uint8 book, uint256 units) internal returns (uint256 r0, uint256 r1) {
        (uint256 a0, uint256 a1) = _bal(who);
        vm.prank(who);
        c.exit(book, units, who);
        (uint256 b0, uint256 b1) = _bal(who);
        return (b0 - a0, b1 - a1);
    }

    function _busySleeve() internal returns (uint32 id) {
        id = _open();
        _removeAll(id);
        Sleeve memory s = c.getSleeve(id);
        c.run(id, abi.encode(_one(_op(-600, 600, int256(_liqFor(-600, 600, s.idle0 / 2, s.idle1 / 2))))));
        _volume(3, 2e19); // fees pending, idle held, a position on
        _syncOracle();
    }

    function test_roundTripCostsOnlyDust_withASleeveHoldingPositionsIdleAndFees() public {
        _busySleeve();
        uint256 u = c.getBook(0).units / 3;
        (uint256 p0, uint256 p1) = _dep(bob, 0, u);
        (uint256 r0, uint256 r1) = _exit(bob, 0, u);
        assertLe(r0, p0);
        assertLe(r1, p1);
        assertLe(p0 - r0, 100);
        assertLe(p1 - r1, 100);
        _assertSolvent();
    }

    function testFuzz_roundTripNeverProfits(uint256 frac) public {
        _busySleeve();
        uint256 u = bound(frac, 1e6, c.getBook(0).units * 3);
        (uint256 p0, uint256 p1) = _dep(bob, 0, u);
        (uint256 r0, uint256 r1) = _exit(bob, 0, u);
        assertLe(r0, p0);
        assertLe(r1, p1);
        assertLe(p0 - r0, 1000);
        assertLe(p1 - r1, 1000);
    }

    function test_depositAndExitAreNotAGainOrALoss() public {
        uint32 id = _open();
        _deploy(id, -60, 60);
        _poke();
        _volume(3, 3e18);
        _syncOracle();
        vm.warp(vm.getBlockTimestamp() + 10 minutes);
        _syncOracle();
        uint256 snap = vm.snapshotState();

        vm.recordLogs();
        c.poke();
        int256 plain = _lastExcess(id);
        assertTrue(plain != 0);

        vm.revertToState(snap);
        _dep(bob, 0, c.getBook(0).units / 2);
        vm.recordLogs();
        c.poke();
        assertApproxEqAbs(_lastExcess(id), plain, 1e13);

        vm.revertToState(snap);
        _exit(address(this), 0, c.getBook(0).units / 3);
        vm.recordLogs();
        c.poke();
        assertApproxEqAbs(_lastExcess(id), plain, 1e13);
    }

    function test_depositKeepsTheSleeveTheSameShareOfTheBook() public {
        uint32 id = _busySleeve();
        uint256 before = (c.sleeveValue(id) * 1e18) / c.bookNav(0);
        _dep(bob, 0, c.getBook(0).units);
        assertApproxEqRel((c.sleeveValue(id) * 1e18) / c.bookNav(0), before, 1e15);
    }

    function test_booksDoNotTouchEachOther() public {
        _busySleeve();
        uint8 m = c.createBook();
        c.bootstrap(m, 100e18, 100e18, address(this));
        Book memory z = c.getBook(0);
        uint256 nav0 = c.bookNav(0);
        _dep(bob, m, c.getBook(m).units / 2);
        _exit(address(this), m, hook.unitsOf(m, address(this)));
        Book memory a = c.getBook(0);
        assertEq(a.reserveL, z.reserveL);
        assertEq(a.cash0, z.cash0);
        assertEq(a.cash1, z.cash1);
        assertEq(c.bookNav(0), nav0);
        _assertSolvent();
    }

    function test_exitAndDepositNeedNoOracle() public {
        _busySleeve();
        oracle.setBroken(true);
        _dep(bob, 0, c.getBook(0).units / 4);
        (uint256 r0, uint256 r1) = _exit(address(this), 0, hook.unitsOf(0, address(this)));
        assertGt(r0 + r1, 0);
        _assertSolvent();
    }

    function test_theLastOneOutEmptiesTheBook() public {
        uint32 id = _busySleeve();
        _exit(address(this), 0, hook.unitsOf(0, address(this)));
        Book memory k = c.getBook(0);
        assertEq(k.units, 0);
        assertEq(k.reserveL, 0);
        assertLe(k.cash0, 10);
        assertLe(k.cash1, 10);
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges.length, 0);
        c.close(id); // and the empty sleeve can still be closed
    }

    function test_badAmountsRevert() public {
        _boot();
        vm.expectRevert(CanaryBase.ZeroShares.selector);
        c.deposit(0, 0, 1e30, 1e30, bob);
        vm.expectRevert(CanaryBase.Slippage.selector);
        c.deposit(0, 1e18, 1, 1, bob);
        vm.prank(bob);
        vm.expectRevert(CanaryBase.BadShares.selector);
        c.exit(0, 1, bob);
        vm.expectRevert(CanaryBase.AlreadyBootstrapped.selector);
        c.bootstrap(0, 1e18, 1e18, bob);
        vm.prank(bob);
        vm.expectRevert(CanaryBase.NotAdmin.selector);
        c.createBook();
    }

    function test_refillPutsCashBackToWork() public {
        uint32 id = _busySleeve();
        c.close(id);
        Book memory z = c.getBook(0);
        _syncOracle();
        c.refill(0);
        Book memory a = c.getBook(0);
        assertGt(a.reserveL, z.reserveL);
        assertLt(a.cash0 + a.cash1, z.cash0 + z.cash1);
        _assertSolvent();
    }
}
