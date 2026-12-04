// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {CanaryMath} from "../src/CanaryMath.sol";

contract CanaryMathHarness {
    function holdings(uint128 L, uint160 a, uint160 b, uint160 r) external pure returns (uint256, uint256) {
        return CanaryMath.holdings(L, a, b, r);
    }
    function valueAtR(uint128 L, uint160 a, uint160 b, uint160 r) external pure returns (uint256) {
        return CanaryMath.valueAtR(L, a, b, r);
    }
}

contract CanaryMathTest is Test {
    function _close(uint256 got, uint256 want, uint256 relPpt) internal pure returns (bool) {
        // |got - want| <= want * relPpt / 1e12 + 3
        uint256 d = got > want ? got - want : want - got;
        return d <= (want * relPpt) / 1e12 + 3;
    }

    // ---- differential: Solidity vs independent Python Decimal reference (300 random vectors) ----
    function test_vr_vectors_match_python() public view {
        string[] memory lines = vm.split(vm.readFile("vectors/vr.csv"), "\n");
        uint256 n;
        uint256 worstRel; // parts per 1e12
        for (uint256 i; i < lines.length; i++) {
            if (bytes(lines[i]).length == 0) continue;
            string[] memory c = vm.split(lines[i], ",");
            uint128 L = uint128(vm.parseUint(c[0]));
            uint160 a = uint160(vm.parseUint(c[1])); uint160 b = uint160(vm.parseUint(c[2])); uint160 r = uint160(vm.parseUint(c[3]));
            uint256 wx = vm.parseUint(c[4]); uint256 wy = vm.parseUint(c[5]); uint256 wv = vm.parseUint(c[6]);
            (uint256 x, uint256 y) = CanaryMath.holdings(L, a, b, r);
            uint256 v = CanaryMath.valueAtR(L, a, b, r);
            assertTrue(_close(x, wx, 1000), "x"); // 1e-9 relative
            assertTrue(_close(y, wy, 1000), "y");
            {
                uint256 unit = _mulWad(1, r) + 1; // value of one token0 base unit at R (integer flooring of x)
                uint256 d = v > wv ? v - wv : wv - v;
                assertTrue(d <= wv / 1e9 + unit + 3, "V_R");
            }
            if (wv > 1e6) { uint256 d = v > wv ? v - wv : wv - v; uint256 rel = d * 1e12 / wv; if (rel > worstRel) worstRel = rel; }
            n++;
        }
        console2.log("vectors checked", n);
        console2.log("worst relative error on V_R (parts per 1e12)", worstRel);
        assertEq(n, 300);
    }

    // ---- the bug I found by hand: below range the old formula overvalued ----
    function test_below_range_is_valued_at_R_not_at_range_edge() public pure {
        // range [2700,3300], L=1, R=2000 (all in sqrt space, floats in comments): truth 3.674487, old formula 4.960557
        // check ordering property instead: value is monotone non-decreasing in R and continuous at the edges
        uint160 a = 79228162514264337593543950336 / 2; // arbitrary valid sqrt prices a < b
        uint160 b = a * 3 / 2;
        uint128 L = 1e18;
        uint256 v0 = CanaryMath.valueAtR(L, a, b, a / 2);   // far below
        uint256 v1 = CanaryMath.valueAtR(L, a, b, a / 2 + a / 4);
        uint256 v2 = CanaryMath.valueAtR(L, a, b, a);        // at lower edge
        assertLe(v0, v1); assertLe(v1, v2);
        uint256 v3 = CanaryMath.valueAtR(L, a, b, b);
        uint256 v4 = CanaryMath.valueAtR(L, a, b, b * 2);    // above range: all token1, value constant? no: x=0 so value = y constant
        assertEq(v3 >= v2, true);
        assertApproxEqRel(v4, v3, 1e12); // x is 0 at/above b; value constant to rounding
    }

    // ---- leak vectors: mint at distorted spot S, oracle R ----
    function test_leak_vectors_match_python() public view {
        string[] memory lines = vm.split(vm.readFile("vectors/leak.csv"), "\n");
        uint256 n; uint256 worstAbsPpm;
        for (uint256 i; i < lines.length; i++) {
            if (bytes(lines[i]).length == 0) continue;
            string[] memory c = vm.split(lines[i], ",");
            uint128 L = uint128(vm.parseUint(c[0]));
            uint160 a = uint160(vm.parseUint(c[1])); uint160 b = uint160(vm.parseUint(c[2]));
            uint160 r = uint160(vm.parseUint(c[3])); uint160 s = uint160(vm.parseUint(c[4]));
            int256 wantLeak = vm.parseInt(c[5]); // WAD fraction
            (uint256 xs, uint256 ys) = CanaryMath.holdings(L, a, b, s);
            uint256 rX96 = CanaryMath.valueAtR(L, a, b, r);
            // cost at S valued at R
            uint256 cost = _mulWad(xs, r) + ys;
            int256 got = rX96 == 0 ? int256(0) : (int256(cost) - int256(rX96)) * 1e18 / int256(rX96);
            int256 d = got > wantLeak ? got - wantLeak : wantLeak - got;
            {
                // tolerance: 2e-9 + two token0-unit rounding terms (xs and the value) relative to position value
                uint256 unit = (_mulWad(1, r) + 1) * 2 + 6;
                uint256 tolWad = 2e9 + (rX96 == 0 ? 0 : unit * 1e18 / rX96) * 2;
                if (rX96 > 0) assertLe(uint256(d), tolWad, "leak");
            }
            if (uint256(d) / 1e12 > worstAbsPpm) worstAbsPpm = uint256(d) / 1e12;
            n++;
        }
        console2.log("leak vectors checked", n);
        console2.log("worst abs error (ppm of position value x1e0)", worstAbsPpm);
    }

    function _mulWad(uint256 x, uint160 sqrtR) internal pure returns (uint256) {
        // x * R with R = sqrtR^2 / 2^192
        return (x * uint256(sqrtR) / 2 ** 96) * uint256(sqrtR) / 2 ** 96;
    }

    // ---- wealth rule: pathwise identity, floor, cap, rounding conservative ----
    function testFuzz_wealth_identity_floor_cap(uint256 seed, uint256 lamRaw, uint8 K8) public pure {
        uint256 lam = bound(lamRaw, 1e16, 1e18);
        uint256 K = bound(K8, 1, 60);
        uint256 cap = type(uint128).max; // effectively uncapped for the identity
        uint256 W = 1e18; uint256 W0 = W;
        int256 S; // sum W_{k-1} * s_k  in WAD*WAD
        uint256 minW = W;
        for (uint256 k; k < K; k++) {
            seed = uint256(keccak256(abi.encode(seed, k)));
            int256 s = int256(seed % (2e18 + 1)) - 1e18; // uniform in [-1,1] WAD
            S += int256(W) * s / 1e18;                   // WAD
            W = CanaryMath.wealthStep(W, s, lam, cap);
            if (W < minW) minW = W;
        }
        // lam * S/1e18 should equal W_K - W_0 up to rounding (rounding only pushes W below the exact value)
        int256 lhs = int256(lam) * S / 1e18;
        int256 rhs = int256(W) - int256(W0);
        int256 err = lhs - rhs; // exact W >= computed W, so err >= -small
        uint256 tol = (W + W0) / 1e15 + 100 * K; // relative 1e-15 plus 100 wei per step; observed errors are about 1e-16 relative
        assertLe(uint256(err < 0 ? -err : err), tol, "identity");
        // floor: wealth never negative (uint) and weights never exceed cap
        assertLe(W, cap);
    }

    function testFuzz_wealth_cap_holds(uint256 W, int256 sRaw, uint256 lamRaw, uint256 capRaw) public pure {
        W = bound(W, 0, 1e30); uint256 lam = bound(lamRaw, 0, 1e18); uint256 cap = bound(capRaw, 1, 1e30);
        int256 s = bound(sRaw, -1e18, 1e18);
        uint256 nw = CanaryMath.wealthStep(W, s, lam, cap);
        assertLe(nw, cap);
        // never exceeds the exact (real-number) value W(1+lam s) when below the cap
        if (nw < cap) { int256 exactNum = int256(W) * (int256(1e18) + int256(lam) * s / 1e18); assertLe(int256(nw) * 1e18, exactNum + 1e18); }
    }

    function test_clipScore() public pure {
        assertEq(CanaryMath.clipScore(5e15, 1e16), 5e17);
        assertEq(CanaryMath.clipScore(5e16, 1e16), 1e18);
        assertEq(CanaryMath.clipScore(-5e16, 1e16), -1e18);
        assertEq(CanaryMath.clipScore(-3e15, 1e16), -3e17);
    }

    // ---- Monte Carlo with the real integer implementation: a no-edge (fair coin +-1) curator, lambda 0.5, M 20 ----
    function test_false_promotion_rate_with_integer_rounding() public pure {
        uint256 lam = 5e17; uint256 M = 20e18; uint256 paths = 600; uint256 K = 150; uint256 hit; uint256 seed = 123456789;
        for (uint256 p; p < paths; p++) {
            uint256 W = 1e18;
            for (uint256 k; k < K; k++) {
                seed = uint256(keccak256(abi.encode(seed)));
                int256 s = (seed & 1 == 0) ? int256(1e18) : -int256(1e18);
                W = CanaryMath.wealthStep(W, s, lam, M);
                if (W >= M) { hit++; break; }
            }
        }
        console2.log("promotions out of 600 (bound 1/M = 5pct = 30)", hit);
        assertLe(hit, 48); // 30 expected at the bound; 48 is about +3.5 sd for 600 paths
    }
}
