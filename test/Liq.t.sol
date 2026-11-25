// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";
import {Liq} from "../src/lib/Liq.sol";

contract LiqHarness {
    function forAmounts(uint160 p, uint160 a, uint160 b, uint256 a0, uint256 a1) external pure returns (uint128) {
        return Liq.forAmounts(p, a, b, a0, a1);
    }
}

contract LiqTest is Test {
    LiqHarness h = new LiqHarness();
    uint160 lo;
    uint160 hi;
    uint160 mid;

    function setUp() public {
        lo = TickMath.getSqrtPriceAtTick(-600);
        hi = TickMath.getSqrtPriceAtTick(600);
        mid = TickMath.getSqrtPriceAtTick(0);
    }

    function test_argumentOrderOfTheRangeDoesntMatter() public view {
        assertEq(Liq.forAmounts(mid, lo, hi, 1e18, 1e18), Liq.forAmounts(mid, hi, lo, 1e18, 1e18));
    }

    function test_belowRangeOnlyToken0Counts() public view {
        uint160 below = TickMath.getSqrtPriceAtTick(-5000);
        assertEq(Liq.forAmounts(below, lo, hi, 1e18, 0), Liq.forAmounts(below, lo, hi, 1e18, 9e30));
        assertEq(Liq.forAmounts(below, lo, hi, 0, 1e18), 0);
    }

    function test_aboveRangeOnlyToken1Counts() public view {
        uint160 above = TickMath.getSqrtPriceAtTick(5000);
        assertEq(Liq.forAmounts(above, lo, hi, 0, 1e18), Liq.forAmounts(above, lo, hi, 9e30, 1e18));
        assertEq(Liq.forAmounts(above, lo, hi, 1e18, 0), 0);
    }

    function test_theScarcerTokenDecides() public view {
        // token0 is the small one: piling on more token1 changes nothing
        uint128 a = Liq.forAmounts(mid, lo, hi, 1e15, 1e27);
        uint128 b = Liq.forAmounts(mid, lo, hi, 1e15, 1e28);
        assertEq(a, b);
        // and the other way round
        assertEq(Liq.forAmounts(mid, lo, hi, 1e27, 1e15), Liq.forAmounts(mid, lo, hi, 1e28, 1e15));
        // a balanced pair buys more than either lopsided one
        assertGt(Liq.forAmounts(mid, lo, hi, 1e18, 1e18), Liq.forAmounts(mid, lo, hi, 1e15, 1e18));
    }

    function test_overflowReverts() public {
        vm.expectRevert(Liq.Overflow128.selector);
        h.forAmounts(mid, lo, TickMath.getSqrtPriceAtTick(60), type(uint128).max, type(uint128).max);
    }

    // buying the liquidity never costs more than the amounts we gave (uniswap rounds the amounts up)
    function testFuzz_amountsNeededFitInsideTheBudget(int24 tp, uint128 a0, uint128 a1) public view {
        tp = int24(bound(tp, -3000, 3000));
        a0 = uint128(bound(a0, 1e6, 1e27));
        a1 = uint128(bound(a1, 1e6, 1e27));
        uint160 p = TickMath.getSqrtPriceAtTick(tp);
        uint128 l = Liq.forAmounts(p, lo, hi, a0, a1);
        uint160 s = p < lo ? lo : (p > hi ? hi : p);
        uint256 need0 = SqrtPriceMath.getAmount0Delta(s, hi, l, true);
        uint256 need1 = SqrtPriceMath.getAmount1Delta(lo, s, l, true);
        assertLe(need0, a0);
        assertLe(need1, a1);
    }
}
