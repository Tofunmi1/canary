// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {Wealth} from "../src/lib/Wealth.sol";
import {Score} from "../src/lib/Score.sol";
import {Liq} from "../src/lib/Liq.sol";

// replays vectors.json (made by test/vectors/gen_vectors.py) through the real libs.
// the python side has its own copy of the maths, so any mismatch = one of them is wrong
contract DifferentialTest is Test {
    uint256 constant WAD = 1e18;
    uint256 constant B = 5e15;
    uint256 constant CAP = 50e18;
    uint256 constant W0 = 1e16;

    // one file per table (gen_vectors.py), parsing one huge file over and over ran the test out of memory
    function _file(string memory table) internal view returns (string memory) {
        return vm.readFile(string.concat("test/vectors/", table, ".json"));
    }
    function _u(string memory table, string memory col) internal view returns (uint256[] memory) {
        return vm.parseJsonUintArray(_file(table), string.concat(".", col));
    }
    function _i(string memory table, string memory col) internal view returns (int256[] memory) {
        return vm.parseJsonIntArray(_file(table), string.concat(".", col));
    }

    function test_wealthStep() public view {
        uint256[] memory w = _u("step", "w");
        int256[] memory x = _i("step", "x");
        uint256[] memory c = _u("step", "c");
        uint256[] memory out = _u("step", "out");
        assertEq(w.length, 3000);
        for (uint256 i; i < w.length; ++i) {
            assertEq(Wealth.step(w[i], x[i], B, c[i], CAP), out[i], "step");
        }
    }

    // whole paths. every epoch has to match python and the scored pnl has to respect the floor
    function test_wealthPathsAndFloor() public view {
        uint256[] memory start = _u("path", "start");
        int256[] memory x = _i("path", "x");
        uint256[] memory c = _u("path", "c");
        uint256[] memory wOut = _u("path", "w");
        uint256 w;
        int256 pnl;
        uint256 over;
        uint256 paths;
        for (uint256 i; i < x.length; ++i) {
            if (start[i] == 1) {
                if (i > 0) _checkFloor(pnl, over);
                w = WAD; pnl = 0; over = 0; ++paths;
            }
            uint256 q = (c[i] * Wealth.weight(W0, w)) / WAD;
            pnl += (int256(q) * x[i]) / int256(WAD);
            if (x[i] < -int256(B)) over += (q * uint256(-x[i] - int256(B))) / WAD;
            w = Wealth.step(w, x[i], B, c[i], CAP);
            assertEq(w, wOut[i], "path");
        }
        _checkFloor(pnl, over);
        assertEq(paths, 200);
    }

    function _checkFloor(int256 pnl, uint256 over) internal pure {
        int256 floor_ = -int256((W0 * B) / WAD) - int256(over);
        assertGe(pnl, floor_ - 1e6); // few wei of rounding slack per epoch
    }

    function test_priceRatio() public view {
        uint256[] memory a = _u("ratio", "now");
        uint256[] memory b = _u("ratio", "then");
        uint256[] memory out = _u("ratio", "out");
        for (uint256 i; i < a.length; ++i) {
            assertEq(Score.priceRatio(uint160(a[i]), uint160(b[i])), out[i], "ratio");
        }
    }

    function test_hedged() public view {
        uint256[] memory ns = _u("hedged", "ns");
        uint256[] memory d = _u("hedged", "d");
        uint256[] memory ne = _u("hedged", "ne");
        uint256[] memory ratio = _u("hedged", "ratio");
        int256[] memory out = _i("hedged", "out");
        for (uint256 i; i < ns.length; ++i) {
            assertEq(Score.hedged(ns[i], d[i], ne[i], ratio[i]), out[i], "hedged");
        }
    }

    function test_executedFraction() public view {
        uint256[] memory cw = _u("frac", "candw");
        uint256[] memory w = _u("frac", "w");
        uint256[] memory out = _u("frac", "out");
        for (uint256 i; i < cw.length; ++i) {
            assertEq(Score.executedFraction(cw[i], W0, w[i]), out[i], "frac");
        }
    }

    function test_valueAndDelta() public view {
        uint256[] memory L = _u("value", "L");
        uint256[] memory a = _u("value", "a");
        uint256[] memory b = _u("value", "b");
        uint256[] memory r = _u("value", "r");
        uint256[] memory v = _u("value", "v");
        uint256[] memory t0 = _u("value", "t0");
        uint256[] memory d = _u("value", "d");
        assertGt(L.length, 1000);
        for (uint256 i; i < L.length; ++i) {
            (uint256 val, uint256 tok0) = Score.valueAtR(uint128(L[i]), uint160(a[i]), uint160(b[i]), uint160(r[i]));
            assertEq(val, v[i], "value");
            assertEq(tok0, t0[i], "token0 part");
            assertEq(Score.delta(val, tok0), d[i], "delta");
        }
    }

    function test_liquidityForAmounts() public view {
        uint256[] memory p = _u("liq", "p");
        uint256[] memory a = _u("liq", "a");
        uint256[] memory b = _u("liq", "b");
        uint256[] memory a0 = _u("liq", "a0");
        uint256[] memory a1 = _u("liq", "a1");
        uint256[] memory out = _u("liq", "out");
        for (uint256 i; i < p.length; ++i) {
            assertEq(Liq.forAmounts(uint160(p[i]), uint160(a[i]), uint160(b[i]), a0[i], a1[i]), out[i], "liq");
        }
    }

    function test_dollarGain() public view {
        uint256[] memory nav = _u("dollar", "nav");
        int256[] memory x = _i("dollar", "x");
        int256[] memory out = _i("dollar", "out");
        for (uint256 i; i < nav.length; ++i) {
            assertEq(Score.dollarGain(nav[i], x[i]), out[i], "dollar");
        }
    }

    function test_excess() public view {
        int256[] memory hc = _i("excess", "hc");
        int256[] memory hf = _i("excess", "hf");
        int256[] memory ho = _i("excess", "ho");
        int256[] memory hi = _i("excess", "hi");
        uint256[] memory has = _u("excess", "has");
        int256[] memory out = _i("excess", "out");
        for (uint256 i; i < hc.length; ++i) {
            assertEq(Score.excess(hc[i], hf[i], ho[i], hi[i], has[i] == 1), out[i], "excess");
        }
    }
}
