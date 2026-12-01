// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {Margin} from "../src/lib/Margin.sol";

// the margin arithmetic, checked by hand before it is allowed anywhere near the hook.
// every case below is a number that can be recomputed on a calculator from the comment above it.
contract MarginTest is Test {
    uint256 constant Q96 = 1 << 96;
    uint256 constant Q128 = 1 << 128;
    uint256 constant WAD = 1e18;

    // one unit of fee per unit liquidity, at price 1, is worth 1.0 after the division by sqrt(q)
    function test_feeNormAtPriceOneIsTheFee() public pure {
        uint256 f = Margin.feeNorm(0, Q128, uint160(Q96));
        assertEq(f, WAD, "token1 side");
        f = Margin.feeNorm(Q128, 0, uint160(Q96));
        assertEq(f, WAD, "token0 side, at par");
    }

    // at price 4 a unit of token0 is worth 4 in token1, so the fee term is 4 / sqrt(4) = 2
    function test_feeNormConvertsToken0AtThePoolPrice() public pure {
        uint256 f = Margin.feeNorm(Q128, 0, uint160(2 * Q96));
        assertEq(f, 2 * WAD, "token0 valued in token1, then divided by sqrt q");
    }

    // doubling the price doubles the token0 term before the sqrt: 8 / sqrt(16) = 2 again
    function test_feeNormIsScaleFree() public pure {
        uint256 a = Margin.feeNorm(Q128, 0, uint160(2 * Q96));
        uint256 b = Margin.feeNorm(Q128, 0, uint160(4 * Q96));
        assertEq(b, a * 2, "q grows as sqrtP^2 and the divisor only as sqrtP");
    }

    // a wild pool: price moves 250 ticks a bar with fees worth 0.0001 of the position. s = 1.25, above the margin
    function test_wildPoolIsAboveOne() public pure {
        uint256 sumTickSq = 250 * 250 * 7; // eight samples, seven steps, all 250 ticks
        uint256 sumFee = 7 * (1e14);       // 0.0001 in WAD per bar
        uint256 s2 = Margin.s2(sumTickSq, sumFee);
        assertGt(s2, WAD, "no width pays");
    }

    // and 100 ticks of the same pool is below it: s = 0.5, a quarter of the variance against the same fees
    function test_halfTheMoveIsBelowOne() public pure {
        uint256 s2 = Margin.s2(100 * 100 * 7, 7 * 1e14);
        assertApproxEqRel(s2, 25e16, 1e14, "s^2 = 0.25");
    }

    // a calm pool: 2 ticks a bar and the same fee. s should be far below 1
    function test_calmPoolIsBelowOne() public pure {
        uint256 sumTickSq = 2 * 2 * 7;
        uint256 sumFee = 7 * 1e14;
        uint256 s2 = Margin.s2(sumTickSq, sumFee);
        assertLt(s2, WAD / 10, "fees cover the loss many times over");
    }

    // s^2 is linear in the squared move and inverse in the fee: twice the move is four times s^2
    function test_s2ScalesAsTheSquareOfTheMove() public pure {
        uint256 a = Margin.s2(100, 1e14);
        uint256 b = Margin.s2(400, 1e14);
        assertApproxEqRel(b, a * 4, 1e12, "variance is quadratic");
        uint256 c = Margin.s2(100, 2e14);
        assertApproxEqRel(c, a / 2, 1e12, "and inverse in fees");
    }

    // the wide end of the closed form: s^2 = 0.25, g = 8bp, w = 8*8e-4*0.25/0.75 = 0.002133 in log price
    // which is 0.002133 / 9.9995e-5 = 21.3 ticks
    function test_halfWidthMatchesTheClosedForm() public pure {
        int24 t = Margin.halfTicks(25e16, 8e14);
        assertEq(t, 21, "w*h = 8 g s^2 / (1 - s^2), in ticks");
    }

    // above the margin there is no width at all, and a width that would exceed the pool is clamped
    function test_halfWidthAboveOneIsZero() public pure {
        assertEq(Margin.halfTicks(WAD, 8e14), 0, "no width pays");
        assertEq(Margin.halfTicks(2 * WAD, 8e14), 0, "and none above it either");
    }

    // the ring word has to survive a negative tick: stablecoin pools sit near zero, ETH pools do not
    function test_packRoundTripsTheTick() public pure {
        int24[5] memory ticks = [int24(-887272), int24(-202280), int24(0), int24(193400), int24(887271)];
        for (uint256 i; i < ticks.length; ++i) {
            uint256 w = Margin.pack(ticks[i], 12345);
            assertEq(Margin.tickOf(w), ticks[i], "tick survives packing");
            assertEq(Margin.feeOf(w), 12345, "fee term survives packing");
        }
    }

    // the variance reads the ring in order, and a window with one sample has no reading rather than a zero
    function test_tickVarianceReadsInOrder() public {
        uint256[8] storage ring = _ring();
        ring[0] = Margin.pack(100, 0);
        ring[1] = Margin.pack(103, 0);
        ring[2] = Margin.pack(99, 0);
        uint256 v = Margin.tickVariance(ring, 2, 3);
        assertEq(v, 9 + 16, "3^2 then 4^2");
        assertEq(Margin.tickVariance(ring, 0, 1), 0, "one sample is not a variance");
    }

    // the same three samples written across the end of the ring read the same: head wraps, the order does not
    function test_tickVarianceWraps() public {
        uint256[8] storage ring = _ring();
        ring[6] = Margin.pack(100, 0);
        ring[7] = Margin.pack(103, 0);
        ring[0] = Margin.pack(99, 0);
        assertEq(Margin.tickVariance(ring, 0, 3), 9 + 16, "100, 103, 99 across the wrap");
    }

    // each sample carries the fee of the interval behind it, so a window of n samples has n - 1 fee terms and the
    // oldest one's is not counted: it belongs to the interval before the window
    function test_feeSumDropsTheOldestTerm() public {
        uint256[8] storage ring = _ring();
        ring[0] = Margin.pack(100, 7); // the oldest: ignored
        ring[1] = Margin.pack(100, 10);
        ring[2] = Margin.pack(100, 32);
        assertEq(Margin.feeSum(ring, 2, 3), 42, "10 + 32");
        assertEq(Margin.feeSum(ring, 0, 1), 0, "one sample has no interval");
    }

    // reads the live ring storage slot: a memory array would not exercise the same code path
    uint256[8] private ringStorage;

    function _ring() private view returns (uint256[8] storage r) {
        return ringStorage;
    }
}
