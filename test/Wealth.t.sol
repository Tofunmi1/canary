// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {Wealth} from "../src/lib/Wealth.sol";

contract WealthHarness {
    function step(uint256 w, int256 x, uint256 b, uint256 c, uint256 cap) external pure returns (uint256) { return Wealth.step(w, x, b, c, cap); }
}

contract WealthTest is Test {
    uint256 constant WAD = 1e18;
    uint256 constant B = 5e15;        // 0.5%
    uint256 constant CAP = 50e18;
    WealthHarness h = new WealthHarness();

    function test_winMultiplies() public pure {
        // x = +0.25%, c = 1: factor 1 + 200 * 0.0025 = 1.5
        assertEq(Wealth.step(WAD, 25e14, B, WAD, CAP), 15e17);
    }

    function test_lossAtClipWipesOut() public pure {
        assertEq(Wealth.step(WAD, -5e15, B, WAD, CAP), 0);
    }

    function test_clipMakesWorseLossesEqual() public pure {
        assertEq(Wealth.step(7e18, -5e15, B, WAD, CAP), Wealth.step(7e18, -9e16, B, WAD, CAP));
    }

    function test_partialExecutionScalesCredit() public pure {
        // c = 10%: x = +0.5% gives factor 1 + 0.1 * 200 * 0.005 = 1.1
        assertEq(Wealth.step(WAD, 5e15, B, 1e17, CAP), 11e17);
    }

    function test_capHolds() public pure {
        assertEq(Wealth.step(49e18, 5e15, B, WAD, CAP), CAP);
    }

    function test_zeroExecutionIsNeutral() public pure {
        assertEq(Wealth.step(3e18, 1e16, B, 0, CAP), 3e18);
    }

    function test_revertsOnBadInputs() public {
        vm.expectRevert(Wealth.BadFraction.selector);
        h.step(WAD, 0, B, WAD + 1, CAP);
        vm.expectRevert(Wealth.BadClip.selector);
        h.step(WAD, 0, 0, WAD, CAP);
    }

    /// The review's two-epoch example: scores +0.5% then -0.5%, w0 = 1%, kappa = 200.
    /// Coupled credit keeps scored P&L at or above the floor -w0/kappa = -0.5 bp (the uncoupled rule gave -0.95 bp).
    function test_twoEpochExampleStaysAboveFloor() public pure {
        uint256 w0 = 1e16;
        uint256 w = WAD;
        int256 pnl;                                    // scored P&L as a WAD fraction of pool NAV
        uint256[2] memory c = [uint256(1e17), WAD];
        int256[2] memory x = [int256(5e15), -5e15];
        for (uint256 i; i < 2; ++i) {
            uint256 q = (c[i] * Wealth.weight(w0, w)) / WAD;   // exposure q_t = c_t * w0 * W_{t-1}
            pnl += (int256(q) * x[i]) / int256(WAD);
            w = Wealth.step(w, x[i], B, c[i], CAP);
        }
        int256 floor_ = -int256((w0 * B) / WAD);       // -w0 / kappa = -w0 * b
        assertGe(pnl, floor_ - 1e6);                   // 1e6 wei of rounding slack
    }

    /// Property: wealth never negative, never above the cap, for any score and any executed fraction.
    function testFuzz_boundedWealth(uint256 w, int256 x, uint256 c) public pure {
        w = bound(w, 0, CAP);
        x = bound(x, -int256(WAD), int256(WAD));
        c = bound(c, 0, WAD);
        assertLe(Wealth.step(w, x, B, c, CAP), CAP);
    }

    /// Property: the scored P&L over a path stays above -w0/kappa when no epoch is worse than -b (spec item 2, no-overshoot case).
    function testFuzz_floorNoOvershoot(uint256 seed) public pure {
        uint256 w0 = 1e16;
        uint256 w = WAD;
        int256 pnl;
        for (uint256 i; i < 40; ++i) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            int256 x = int256(seed % 2e16) - int256(B);          // in [-b, +1.5%]
            uint256 c = (uint256(keccak256(abi.encode(seed))) % 11) * 1e17; // 0, 10%, ... 100%
            uint256 q = (c * Wealth.weight(w0, w)) / WAD;
            pnl += (int256(q) * x) / int256(WAD);
            w = Wealth.step(w, x, B, c, type(uint256).max);       // floor holds for the uncapped rule
        }
        assertGe(pnl, -int256((w0 * B) / WAD) - 1e9);
    }
}
