// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import {BatchStrategy} from "../src/periphery/BatchStrategy.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// the four things that were broken in the old design, replayed against this one
contract FlawsTest is Fixture {
    address bob = address(0xB0B);

    // opens, and earns by doing what the yardstick cant: a range tighter than its narrowest band, while the price sits still
    function _earner(uint8 book) internal returns (uint32 id) {
        id = c.openSleeve(book, address(batch), 4e18, MIN_BOND);
        c.fund(id, 1e18);
        _deploy(id, -60, 60);
        _poke(); // first epoch starts
        _volume(6, 3e18);
        _poke(); // scored
    }

    // 1. a later sleeve must never get an earlier curator's unvested fees
    function test_flaw1_aNewSleeveCannotInheritFees() public {
        _boot();
        c.createBook(); // roomier numbers dont matter, the id does
        uint32 a = _earner(0);
        uint256 escrow = c.getBook(0).escrow;
        assertGt(escrow, 0, "setup: A earned nothing");
        c.close(a);
        vm.warp(vm.getBlockTimestamp() + 1 days);
        c.withdrawBond(a);

        _fundUser(bob);
        _syncOracle();
        vm.prank(bob);
        uint32 b = c.openSleeve(0, address(batch), 1e18, MIN_BOND);
        assertTrue(b != a);
        vm.warp(vm.getBlockTimestamp() + 22 days);
        vm.prank(bob);
        assertEq(c.releaseVested(b), 0);
        assertEq(hook.unitsOf(0, bob), 0);

        uint256 mine = hook.unitsOf(0, address(this));
        uint256 got = c.releaseVested(a); // A still gets its own
        assertGt(got, 0);
        assertEq(hook.unitsOf(0, address(this)) - mine, got);
    }

    // 2. fees go to the book that owns the position, whatever path collects them
    function test_flaw2_feesStayInTheirOwnBook() public {
        _boot();
        uint8 m = c.createBook();
        c.bootstrap(m, 500e18, 500e18, address(this));
        uint32 id = c.openSleeve(m, address(batch), 4.7e18, MIN_BOND);
        _deploy(id, -600, 600);
        _volume(4, 2e19);
        _syncOracle();
        Book memory z0 = c.getBook(0);
        Book memory z1 = c.getBook(m);
        // a partial move inside a session: this is the path that leaked before
        Sleeve memory s = c.getSleeve(id);
        c.run(id, abi.encode(_one(_op(-600, 600, -int256(uint256(s.ranges[0].L) / 10)))));
        Book memory a0 = c.getBook(0);
        Book memory a1 = c.getBook(m);
        assertEq(a0.bank0 + a0.bank1, z0.bank0 + z0.bank1, "book 0 got another book's fees");
        assertEq(a0.cash0, z0.cash0);
        assertEq(a0.cash1, z0.cash1);
        assertGt(a1.bank0 + a1.bank1, z1.bank0 + z1.bank1);
        _assertSolvent();
    }

    // 3. start small holds in every book, however small it is
    function test_flaw3_aNewSleeveIsAboutOnePercentOfItsOwnBook() public {
        _boot();
        uint8 m = c.createBook();
        c.bootstrap(m, 4e18, 4e18, address(this));
        uint256 nav = c.bookNav(m);
        vm.expectPartialRevert(CanaryBase.OverCap.selector);
        c.openSleeve(m, address(batch), nav / 50, MIN_BOND); // 2%
        uint32 id = c.openSleeve(m, address(batch), (nav * 99) / 10_000, MIN_BOND);
        assertLe(c.sleeveValue(id), nav / 100);
        vm.expectPartialRevert(CanaryBase.OverCap.selector);
        c.fund(id, nav / 100); // and funding cannot walk past it either
    }

    // 4. holding what the yardstick holds and doing nothing earns nothing, in any book. the yardstick is a quarter each
    // on full range and the three bands, so a sleeve that puts exactly that on must come out level
    function _holdTheMix(uint8 book) internal returns (uint32 id) {
        id = c.openSleeve(book, address(batch), 3e18, MIN_BOND);
        Sleeve memory s = c.getSleeve(id);
        int24[4] memory half = [int24(887220), 120, 600, 1800];
        BatchStrategy.Op[] memory ops = new BatchStrategy.Op[](4);
        for (uint256 i; i < 4; ++i) {
            ops[i] = _op(-half[i], half[i], int256(_liqFor(-half[i], half[i], s.idle0 / 4, s.idle1 / 4)));
        }
        c.run(id, abi.encode(ops));
    }

    function test_flaw4_holdingTheYardstickMixEarnsNothing() public {
        _boot();
        uint8 m = c.createBook();
        c.bootstrap(m, 500e18, 500e18, address(this));
        uint32 a = _holdTheMix(0);
        uint32 b = _holdTheMix(m);
        _poke();
        for (uint256 r; r < 6; ++r) {
            _volume(2, 2e19);
            vm.recordLogs();
            _poke();
            int256 x = _lastExcess(b);
            // level to within the 0.1% of idle the sizing leaves behind: never above, barely below
            assertLe(x, 1e12);
            assertGt(x, -2e13);
        }
        for (uint256 i; i < 2; ++i) {
            Sleeve memory s = c.getSleeve(i == 0 ? a : b);
            assertLe(s.W, WAD);
            assertGt(s.W, (WAD * 97) / 100);
        }
        assertEq(c.getBook(0).escrow + c.getBook(m).escrow, 0); // and nobody is charged a fee
    }

    // NOT guaranteed, and pinned here so nobody assumes it is: ONE of the bands held alone does earn in a market that
    // happens to suit that width, because it beats the average of the four. same for any other single width
    function test_flaw4_oneBandAloneCanStillEarnWhenTheMarketSuitsIt() public {
        _boot();
        uint32 id = c.openSleeve(0, address(batch), 3e18, MIN_BOND);
        _deploy(id, -120, 120);
        _poke();
        for (uint256 r; r < 6; ++r) {
            _volume(2, 2e19); // calm: price keeps coming back, the narrow band wins
            _poke();
        }
        assertGt(c.getSleeve(id).W, WAD);
        assertGt(c.getBook(0).escrow, 0); // it is even charged for
    }

    // static ranges that are not one of the bands. measured, not asserted away
    function test_flaw4_measureStaticRangesOffTheYardstick() public {
        _boot();
        int24[5] memory lo = [int24(-60), -180, -300, -1200, -60];
        int24[5] memory hi = [int24(60), 180, 300, 1200, 180];
        uint256 snap = vm.snapshotState();
        string[3] memory regime = ["quiet (price moves ~0.2%)", "medium (~0.9%)", "wide swings (~1.7%)"];
        uint256[3] memory size = [uint256(1e19), 4.5e19, 8.5e19];
        for (uint256 k; k < 3; ++k) {
            console2.log(regime[k]);
            for (uint256 i; i < 5; ++i) {
                vm.revertToState(snap);
                uint32 id = c.openSleeve(0, address(batch), 3e18, MIN_BOND);
                _deploy(id, lo[i], hi[i]);
                _poke();
                for (uint256 r; r < 6; ++r) {
                    _swap(true, size[k]);
                    _poke(); // score with the price away from the open
                    _swap(false, size[k]);
                    _poke();
                }
                Sleeve memory s = c.getSleeve(id);
                console2.log("   range lo(-)/hi, wealth x1e3:", uint256(int256(-lo[i])), uint256(int256(hi[i])), s.W / 1e15);
            }
        }
    }
}
