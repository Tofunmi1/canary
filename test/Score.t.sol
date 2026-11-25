// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {Score} from "../src/lib/Score.sol";
import {Wealth} from "../src/lib/Wealth.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract ScoreHarness {
    function priceRatio(uint160 a, uint160 b) external pure returns (uint256) { return Score.priceRatio(a, b); }
    function hedged(uint256 ns, uint256 d, uint256 ne, uint256 r) external pure returns (int256) { return Score.hedged(ns, d, ne, r); }
}

contract ScoreTest is Test {
    uint256 constant WAD = 1e18;
    uint256 constant B = 5e15;
    uint256 constant CAP = 50e18;
    ScoreHarness h = new ScoreHarness();

    // ---- price ratio
    function test_priceRatioIsSquareOfSqrtRatio() public pure {
        // sqrt price up 10% -> price up 21%
        assertEq(Score.priceRatio(11, 10), 1.21e18);
        assertEq(Score.priceRatio(7, 7), WAD);
        assertEq(Score.priceRatio(1, 2), 0.25e18);
    }

    function test_priceRatioRejectsZeroBase() public {
        vm.expectRevert(Score.ZeroPrice.selector);
        h.priceRatio(5, 0);
    }

    // ---- hedged return (the worked example from the book: delta 0.30 vs 0.50, ETH -10%)
    function test_hedgedStripsDirection() public pure {
        // exposure alone: NAV falls delta * 10%
        assertEq(Score.hedged(100e18, 0.3e18, 97e18, 0.9e18), 0);
        assertEq(Score.hedged(100e18, 0.5e18, 95e18, 0.9e18), 0);
    }

    function test_hedgedRawWouldHaveRewardedLessExposure() public pure {
        // candidate and twin earn the same real edge of +1%; raw returns differ only by exposure
        int256 hc = Score.hedged(100e18, 0.3e18, 98e18, 0.9e18); // -3% exposure +1% edge
        int256 ht = Score.hedged(100e18, 0.5e18, 96e18, 0.9e18); // -5% exposure +1% edge
        assertEq(hc, 0.01e18);
        assertEq(hc, ht);
    }

    function test_piecewiseHedgeUsesExposureOnlyWhileItWasHeld() public pure {
        uint256 firstMove = Score.priceRatio(11, 10);
        int256 earnedFromPrice = Score.exposurePnl(50e18, firstMove);
        assertEq(earnedFromPrice, 10.5e18);
        uint256 navAfterExit = 110.5e18;
        assertEq(Score.hedgedSegments(100e18, navAfterExit, earnedFromPrice, 0, firstMove), 0);
        assertLt(Score.hedged(100e18, 0.5e18, navAfterExit, Score.priceRatio(121, 100)), 0);
    }

    function test_hedgedEmptySleeveScoresZero() public pure {
        assertEq(Score.hedged(0, 0.5e18, 123e18, 2e18), 0);
    }

    function test_hedgedRejectsDeltaAboveOne() public {
        vm.expectRevert(Score.BadDelta.selector);
        h.hedged(1e18, WAD + 1, 1e18, WAD);
    }

    function testFuzz_hedgedZeroWhenNavTracksDelta(uint96 nav, uint64 deltaRaw, uint64 ratioRaw) public pure {
        uint256 navS = uint256(nav) + 1e12;
        uint256 d = uint256(deltaRaw) % (WAD + 1);
        uint256 r = 0.5e18 + uint256(ratioRaw) % 2e18; // price ratio in [0.5, 2.5)
        int256 move = int256(r) - int256(WAD);
        uint256 navE = uint256(int256(navS) + int256(navS) * int256(d) * move / int256(WAD) / int256(WAD));
        int256 hh = Score.hedged(navS, d, navE, r);
        // rounding only: a few wei per WAD of nav
        assertApproxEqAbs(hh, 0, 3e6);
    }

    // ---- excess and benchmark
    function test_excessUsesBestControl() public pure {
        assertEq(Score.excess(5e15, 2e15, 3e15, 4e15, true), 1e15);   // incumbent is the best control
        assertEq(Score.excess(5e15, 2e15, 3e15, 4e15, false), 2e15);  // incumbent itself: no incumbent control
        assertEq(Score.excess(5e15, 6e15, 3e15, 4e15, true), -1e15);  // full-range twin is the best control
    }

    // (h_c - h_f) = (h_own - h_f) + (h_c - h_own): a sleeve that never moves has no management score
    function testFuzz_identityConfigPlusManagement(int64 c, int64 f, int64 o) public pure {
        assertEq((int256(c) - f), (int256(o) - f) + (int256(c) - o));
    }

    function testFuzz_staticCandidateCannotWin(int64 hFull, int64 hOwnAndCand, int64 hInc, bool hasInc) public pure {
        // a never-moved candidate has h_cand == h_own, so excess is at most zero
        int256 x = Score.excess(hOwnAndCand, hFull, hOwnAndCand, hInc, hasInc);
        assertLe(x, 0);
    }

    function testFuzz_excessNeverAboveGapToFullRange(int64 c, int64 f, int64 o, int64 i, bool hasInc) public pure {
        assertLe(Score.excess(c, f, o, i, hasInc), int256(c) - f);
        assertLe(Score.excess(c, f, o, i, hasInc), int256(c) - o);
    }

    // ---- executed fraction (the c_t of spec item 2)
    function test_executedFractionFullWhenUncapped() public pure {
        assertEq(Score.executedFraction(0.01e18, 0.01e18, WAD), WAD);
    }

    function test_executedFractionReflectsStressCap() public pure {
        // wealth 5x -> allowance 5%; stress cap holds the weight at 0.5%
        assertEq(Score.executedFraction(0.005e18, 0.01e18, 5e18), 0.1e18);
    }

    function test_executedFractionZeroAllowance() public pure {
        assertEq(Score.executedFraction(0, 0.01e18, 0), 0);
    }

    function testFuzz_executedFractionBounded(uint128 candW, uint64 w0, uint128 wealth) public pure {
        assertLe(Score.executedFraction(candW, w0, wealth), WAD);
    }

    // ---- fee side stays in dollars and unclipped
    function test_dollarGainIsNotClipped() public pure {
        assertEq(Score.dollarGain(1000e18, -0.18e18), -180e18);
        assertEq(Score.dollarGain(1000e18, 0.002e18), 2e18);
    }

    // ---- wiring with Wealth: the loss floor -w0/kappa survives a capped exposure
    function test_cappedExposureKeepsLossFloor() public pure {
        uint256 c = Score.executedFraction(0.005e18, 0.01e18, 5e18); // 0.1
        uint256 w = Wealth.step(5e18, -0.18e18, B, c, CAP);          // gap day, loss far beyond the clip
        // clipped at -b: factor 1 - 200 * 0.1 * 0.005 = 0.9
        assertEq(w, 4.5e18);
        // real loss to the pool = weight * hedged loss, bounded by the stress budget, not by the score
        int256 dollar = Score.dollarGain(100e18, -0.18e18);
        assertEq(dollar, -18e18);
    }

    // ---- value at the outside price (uses Uniswap's SqrtPriceMath underneath)
    function test_valueSymmetricRangeAtCentre() public pure {
        uint160 a = TickMath.getSqrtPriceAtTick(-600);
        uint160 b = TickMath.getSqrtPriceAtTick(600);
        uint160 mid = TickMath.getSqrtPriceAtTick(0);
        (uint256 v, uint256 t0) = Score.valueAtR(1e18, a, b, mid);
        assertApproxEqAbs(Score.delta(v, t0), 0.5e18, 1e9);
        assertGt(v, 0);
    }

    function test_deltaIsOneBelowRangeAndZeroAbove() public pure {
        uint160 a = TickMath.getSqrtPriceAtTick(-600);
        uint160 b = TickMath.getSqrtPriceAtTick(600);
        (uint256 v, uint256 t0) = Score.valueAtR(1e18, a, b, a / 2);
        assertEq(Score.delta(v, t0), WAD);
        (v, t0) = Score.valueAtR(1e18, a, b, b + b / 2);
        assertEq(Score.delta(v, t0), 0);
    }

    function test_valueMatchesClosedForm() public pure {
        // V = L (2s - s^2/sb - sa) in real units, s = sqrt(R) inside the range
        uint160 a = TickMath.getSqrtPriceAtTick(-600);
        uint160 b = TickMath.getSqrtPriceAtTick(600);
        uint160 s = TickMath.getSqrtPriceAtTick(200);
        (uint256 v,) = Score.valueAtR(1e18, a, b, s);
        uint256 expect = (1e18 * (2 * uint256(s) - uint256(s) * uint256(s) / uint256(b) - uint256(a))) / (1 << 96);
        assertApproxEqRel(v, expect, 1e9);
    }

    function test_deltaOfEmptySleeveIsZero() public pure {
        assertEq(Score.delta(0, 0), 0);
    }

    function testFuzz_valueNeverFallsAsPriceRises(int24 t1, int24 t2) public pure {
        t1 = int24(bound(t1, -1500, 1500));
        t2 = int24(bound(t2, -1500, 1500));
        if (t1 > t2) (t1, t2) = (t2, t1);
        uint160 a = TickMath.getSqrtPriceAtTick(-600);
        uint160 b = TickMath.getSqrtPriceAtTick(600);
        (uint256 v1,) = Score.valueAtR(1e18, a, b, TickMath.getSqrtPriceAtTick(t1));
        (uint256 v2,) = Score.valueAtR(1e18, a, b, TickMath.getSqrtPriceAtTick(t2));
        assertGe(v2 + 1e3, v1);
    }
}
