// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {CanaryMath} from "../src/CanaryMath.sol";
import {ChainlinkRefOracle, IAggregatorV3} from "../src/ChainlinkRefOracle.sol";

contract MockAggregator is IAggregatorV3 {
    int256 public answer; uint256 public updatedAt; uint8 public immutable decimals;
    constructor(uint8 d) { decimals = d; }
    function set(int256 a, uint256 t) external { answer = a; updatedAt = t; }
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) { return (1, answer, updatedAt, updatedAt, 1); }
}

/// the repaired betting rule: unclipped, floored at zero, cap on the wealth
contract BetStepTest is Test {
    uint256 constant WAD = 1e18;

    function test_unclipped_and_killed_by_a_loss_beyond_b() public pure {
        uint256 b = 5e15; // 0.5%: kappa = 200
        assertEq(CanaryMath.betStep(WAD, 0, b, WAD, 20 * WAD), WAD);
        assertEq(CanaryMath.betStep(WAD, int256(b) / 2, b, WAD, 20 * WAD), 1.5e18, "a gain of b/2 grows wealth by 50%, not capped at b");
        assertEq(CanaryMath.betStep(WAD, -int256(b) / 2, b, WAD, 20 * WAD), 0.5e18);
        assertEq(CanaryMath.betStep(WAD, -int256(b), b, WAD, 20 * WAD), 0, "a loss of b zeroes wealth");
        assertEq(CanaryMath.betStep(WAD, -int256(b) * 10, b, WAD, 20 * WAD), 0, "a loss beyond b stays at zero, no negative wealth");
        assertEq(CanaryMath.betStep(WAD, int256(b) * 100, b, WAD, 20 * WAD), 20 * WAD, "capped");
    }

    /// path-wise floor T2': sum W_{k-1} x_k  >=  -(1 + sum W_{k-1} kappa (-x_k - b)^+ ) / kappa, with kappa = lam / b, w0 = 1
    function testFuzz_floor_with_gap_term(uint256 seed, uint256 lamRaw, uint8 K8, uint8 capRaw) public pure {
        uint256 b = 1e16; uint256 lam = bound(lamRaw, 1e17, 1e18); uint256 K = bound(K8, 5, 120); uint256 cap = bound(capRaw, 2, 40) * WAD;
        uint256 W = WAD; int256 S; uint256 extra; // WAD scale: S in 1e36 units? keep both in WAD*WAD via explicit scaling below
        int256 minS;
        for (uint256 k; k < K; k++) {
            seed = uint256(keccak256(abi.encode(seed, k)));
            // skewed epoch excess: usually +-0.2%, sometimes a gap loss up to 30% (the "pennies before a crash" shape)
            int256 x = int256(seed % 4e15) - 2e15;
            if (seed % 17 == 0) x = -int256((seed >> 64) % 3e17);
            S += int256(W) * x / int256(WAD);
            if (S < minS) minS = S;
            // gap term: W * kappa * (-x - b)^+  where kappa = lam / b  ->  W * lam * (-x - b)^+ / b
            if (-x > int256(b)) extra += W * lam / WAD * (uint256(-x) - b) / b;
            W = CanaryMath.betStep(W, x, b, lam, cap);
        }
        // bound = -(1 + extra/WAD) / kappa = -(WAD + extra) * b / (lam * WAD)   (all in WAD)
        int256 bound = -int256((WAD + extra) * b / lam);
        assertGe(minS, bound - int256(K * 1000), "lifetime scored loss within w0/kappa plus the gap term");
    }

    /// no skill, no gap: wealth hits the cap with probability at most 1/M (Ville), with the integer implementation
    function test_false_promotion_rate_unclipped_symmetric() public pure {
        uint256 b = 1e16; uint256 lam = 5e17; uint256 M = 20e18; uint256 paths = 600; uint256 K = 150; uint256 hit; uint256 seed = 424242;
        for (uint256 p; p < paths; p++) {
            uint256 W = WAD;
            for (uint256 k; k < K; k++) {
                seed = uint256(keccak256(abi.encode(seed)));
                int256 x = (seed & 1 == 0) ? int256(b) / 2 : -int256(b) / 2;   // fair coin, never worse than b: no gap
                W = CanaryMath.betStep(W, x, b, lam, M);
                if (W >= M) { hit++; break; }
            }
        }
        console2.log("promotions out of 600 (bound 1/M = 5pct = 30)", hit);
        assertLe(hit, 48);
    }
}

contract ChainlinkRefOracleTest is Test {
    function _price(MockAggregator m, uint8 d0, uint8 d1, bool inv) internal returns (uint160 s, uint256 t) {
        ChainlinkRefOracle o = new ChainlinkRefOracle(m, d0, d1, inv); return o.latest();
    }
    function test_eth_usdc() public {
        MockAggregator m = new MockAggregator(8); m.set(2000_00000000, 1234);
        (uint160 s, uint256 t) = _price(m, 18, 6, false);
        assertEq(t, 1234); assertApproxEqRel(uint256(s), 3543191142285914205922034, 1e6, "sqrt(2e-9) * 2^96");
        int24 tick = TickMath.getTickAtSqrtPrice(s); assertApproxEqAbs(int256(tick), -200312, 1, "tick of ETH at 2000 USDC (ln(2e-9) / ln(1.0001))");
    }
    function test_wbtc_usdc_and_inverted_feed() public {
        MockAggregator m = new MockAggregator(8); m.set(77000_00000000, 1);
        (uint160 s,) = _price(m, 8, 6, false); assertApproxEqRel(uint256(s), 2198492287056687444532832329537, 1e6);
        MockAggregator n = new MockAggregator(8); n.set(5000, 1);   // quotes token0 per token1: 0.00005, i.e. token1 = 20000 token0
        (uint160 s2,) = _price(n, 18, 6, true); assertApproxEqRel(uint256(s2), 11204554194957227983746388, 1e6);
    }
    function test_bad_answer_is_no_reference() public {
        MockAggregator m = new MockAggregator(8); m.set(0, 99);
        (uint160 s, uint256 t) = _price(m, 18, 6, false); assertEq(s, 0); assertEq(t, 99);
        m.set(-5, 100); (s, t) = _price(m, 18, 6, false); assertEq(s, 0);
    }
    function testFuzz_matches_exact_ratio(uint64 answer) public {
        answer = uint64(bound(answer, 1e6, 1e14));
        MockAggregator m = new MockAggregator(8); m.set(int256(uint256(answer)), 1);
        (uint160 s,) = _price(m, 18, 6, false);
        // s^2 / 2^192 should equal answer * 1e6 / (1e8 * 1e18) to within rounding
        uint256 rhs = FullMath.mulDiv(uint256(answer) * 1e6, uint256(1) << 192, 1e26);
        assertApproxEqRel(uint256(s) * uint256(s), rhs, 1e9);
    }
}
