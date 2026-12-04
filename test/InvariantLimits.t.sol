// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import "../src/lib/Types.sol";
import {Walk} from "./Invariant.t.sol";

// the claims on the front page, one invariant each, under the same random walk of users, curators, traders and keepers.
// the walk here also runs with a real daily loss limit, which the plain Invariant walk leaves off
contract LimitWalk is Walk {
    uint256 public hurt; // times somebody else's share of a book lost value because of a deposit or an exit
    uint256 public worstDrop; // the biggest such loss seen, in parts per 1e18 of a unit's value
    uint256 public checked; // how many deposits and exits were measured, so the check cant pass by never running

    function _cfg() internal pure override returns (Config memory k) {
        k = super._cfg();
        k.runLossPerDay = 5e13; // 0.005% of a book a day, the deploy value
    }

    // value of one unit of a book, in token1, at the oracle's price. 0 when it cant be read right now
    function _perUnit(uint8 book) internal returns (uint256 v) {
        uint256 u = c.getBook(book).units;
        if (u == 0) return 0;
        _syncOracle();
        try c.bookNav(book) returns (uint256 nav) {
            v = nav * 1e18 / u;
        } catch {}
    }

    function _measure(uint8 book, uint256 before) internal {
        uint256 after_ = _perUnit(book);
        if (before == 0 || after_ == 0) return;
        ++checked;
        // 1e-9 of slack for rounding in the share maths
        if (after_ + before / 1e9 < before) {
            ++hurt;
            uint256 d = (before - after_) * 1e18 / before;
            if (d > worstDrop) worstDrop = d;
        }
    }

    function depositFair(uint256 a, uint256 b, uint256 amt) external {
        uint8 book = uint8(b % 2);
        uint256 before = _perUnit(book);
        this.deposit(a, b, amt);
        _measure(book, before);
    }

    function exitFair(uint256 a, uint256 b, uint256 amt) external {
        uint8 book = uint8(b % 2);
        uint256 before = _perUnit(book);
        this.exit(a, b, amt);
        _measure(book, before);
    }

    // a sleeve's record is positive and never above its cap, however it got there
    function checkLimit() external view {
        uint256 cap = _cfg().mCap;
        uint32[] memory ids = c.liveSleeves();
        for (uint256 i; i < ids.length; ++i) {
            uint256 W = c.getSleeve(ids[i]).W;
            assertGt(W, 0, "a record fell to nothing and the sleeve is still live");
            assertLe(W, cap, "a record went above its cap");
        }
    }

    // for the coverage test: how many sleeves are live, and whether any record is off its starting value
    function liveCount() external view returns (uint256) {
        return c.liveSleeves().length;
    }

    function anyMoved() external view returns (bool) {
        uint32[] memory ids = c.liveSleeves();
        for (uint256 i; i < ids.length; ++i) if (c.getSleeve(ids[i]).W != 1e18) return true;
        return false;
    }

    // the sizes the contracts promise: five live sleeves, six ranges each, four books
    function checkSizes() external view {
        uint32[] memory ids = c.liveSleeves();
        assertLe(ids.length, 5, "more than five live sleeves");
        for (uint256 i; i < ids.length; ++i) assertLe(c.getSleeve(ids[i]).ranges.length, 6, "more than six ranges");
        assertLe(uint256(hook.bookCount()), 4, "more than four books");
    }

    // every holder's units, plus the ones still vesting, never exceed what the book says exist
    function checkUnits() external view {
        for (uint8 b; b < hook.bookCount(); ++b) {
            uint256 held = hook.unitsOf(b, address(this));
            for (uint256 i; i < 3; ++i) held += hook.unitsOf(b, who[i]);
            Book memory k = c.getBook(b);
            assertLe(held, k.units, "holders own more units than exist");
            assertLe(k.escrow, k.units, "vesting units exceed the book");
        }
    }

    // money in positions or lent out never goes past what the book has, so the sum of what is owed stays real
    function checkReserve() external view {
        for (uint8 b; b < hook.bookCount(); ++b) assertTrue(c.getBook(b).units != 0 || c.getBook(b).reserveL == 0, "reserve with no owners");
    }
}

contract InvariantLimitsTest is Test {
    LimitWalk walk;

    function setUp() public {
        walk = new LimitWalk();
        walk.init();
        bytes4[] memory sel = new bytes4[](11);
        sel[0] = LimitWalk.depositFair.selector;
        sel[1] = LimitWalk.exitFair.selector;
        sel[2] = Walk.open.selector;
        sel[3] = Walk.session.selector;
        sel[4] = Walk.trade.selector;
        sel[5] = Walk.poke.selector;
        sel[6] = Walk.fundRelease.selector;
        sel[7] = Walk.stopOrClose.selector;
        sel[8] = Walk.vest.selector;
        sel[9] = Walk.auto_.selector;
        sel[10] = Walk.vaults.selector;
        targetContract(address(walk));
        targetSelector(FuzzSelector(address(walk), sel));
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_aRecordStaysInsideItsCap() public view {
        walk.checkLimit();
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_theFixedSizesHold() public view {
        walk.checkSizes();
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_unitsNeverExceedWhatExists() public view {
        walk.checkUnits();
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_nobodyLosesBecauseSomeoneElseDepositsOrLeaves() public view {
        assertEq(walk.hurt(), 0, "a deposit or an exit cost the other holders");
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_theFundIsAlwaysSolvent() public {
        walk.check();
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_everyoneCanAlwaysLeaveUnderTheRealLimit() public {
        walk.drain();
    }
}

// guards against invariants that pass because the walk never gets anywhere: a long seeded run that must measure
// deposits and exits, open sleeves, and move some sleeve's record off its starting value
contract LimitWalkCoverageTest is Test {
    function test_theLimitWalkReachesRealStates() public {
        LimitWalk walk = new LimitWalk();
        walk.init();
        bool moved;
        uint256 mostLive;
        for (uint256 i; i < 1200; ++i) {
            uint256 r = uint256(keccak256(abi.encode("limits", i)));
            uint256 k = r % 11;
            uint256 a = r >> 16;
            uint256 b = r >> 80;
            uint256 d = r >> 160;
            if (k == 0) walk.depositFair(a, b, d);
            else if (k == 1) walk.exitFair(a, b, d);
            else if (k == 2) walk.open(a, b);
            else if (k == 3) walk.session(a, b);
            else if (k == 4) walk.trade(a, b % 2 == 0);
            else if (k == 5) walk.poke(a);
            else if (k == 6) walk.fundRelease(a, b, d % 2 == 0);
            else if (k == 7) walk.stopOrClose(a, d % 4 == 0);
            else if (k == 8) walk.vest(a);
            else if (k == 9) walk.auto_(a, b);
            else walk.vaults(a, b);
            walk.checkLimit();
            walk.checkSizes();
            walk.checkUnits();
            walk.check();
            if (walk.liveCount() > mostLive) mostLive = walk.liveCount();
            if (walk.anyMoved()) moved = true;
        }
        assertGt(walk.checked(), 20, "too few deposits and exits were measured");
        assertGt(mostLive, 1, "sleeves never opened");
        assertTrue(moved, "no sleeve record ever moved, so the cap was never tested");
        assertEq(walk.hurt(), 0, "a deposit or an exit cost the other holders");
    }
}
