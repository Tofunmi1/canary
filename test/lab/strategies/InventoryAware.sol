// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabStrategy} from "../base/LabStrategy.sol";

// INVENTORY AWARE, never swaps. all spare eth rests in a range just above the price (sold as it rises), all spare
// dollars in one just below (spent as it falls). whichever side is heavier sits closer to the price so it works off
// first. re-placed when the price gets far from where the pair was set
abstract contract InventoryAwareBase is LabStrategy {
    int24 internal anchor;

    function _width() internal pure virtual returns (int24); // ticks each side covers
    function _gapMax() internal pure virtual returns (int24); // furthest the light side is held back
    function _move() internal pure virtual returns (int24); // re-place after the price has gone this far

    function _onStart() internal override {
        _place();
    }

    function _onBar() internal override {
        (, int24 t) = _spot();
        int24 d = t > anchor ? t - anchor : anchor - t;
        if (d < _move()) return;
        _removeAll();
        _place();
    }

    function _place() private {
        (uint160 p, int24 t) = _spot();
        anchor = t;
        (uint256 a0, uint256 a1) = _bal();
        uint256 v0 = _in1(a0, 0, p);
        uint256 total = v0 + a1;
        if (total == 0) return;
        // 0 = all dollars, 10000 = all eth
        uint256 heavy0 = (v0 * 10_000) / total;
        int24 sp = env.key.tickSpacing;
        // the eth range starts further above when we are short of eth, the dollar range further below when long of it
        int24 gap0 = _floorTick(int24(int256((uint256(uint24(_gapMax())) * (10_000 - heavy0)) / 10_000)));
        int24 gap1 = _floorTick(int24(int256((uint256(uint24(_gapMax())) * heavy0) / 10_000)));
        int24 base = _floorTick(t);
        if (a0 != 0) _addRange(base + sp + gap0, base + sp + gap0 + _width(), a0, 0);
        if (a1 != 0) _addRange(base - gap1 - _width(), base - gap1, 0, a1);
    }
}

contract InventoryTight is InventoryAwareBase {
    function name() external pure override returns (string memory) {
        return "inventory aware, tight";
    }

    function _width() internal pure override returns (int24) { return 200; }
    function _gapMax() internal pure override returns (int24) { return 100; }
    function _move() internal pure override returns (int24) { return 150; }
}

contract InventoryMid is InventoryAwareBase {
    function name() external pure override returns (string memory) {
        return "inventory aware, medium";
    }

    function _width() internal pure override returns (int24) { return 600; }
    function _gapMax() internal pure override returns (int24) { return 200; }
    function _move() internal pure override returns (int24) { return 300; }
}

contract InventoryWide is InventoryAwareBase {
    function name() external pure override returns (string memory) {
        return "inventory aware, wide and patient";
    }

    function _width() internal pure override returns (int24) { return 1800; }
    function _gapMax() internal pure override returns (int24) { return 400; }
    function _move() internal pure override returns (int24) { return 900; }
}
