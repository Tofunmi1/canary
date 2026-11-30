// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabStrategy} from "../base/LabStrategy.sol";

// no swapping ever. rest one token just past the price as a maker order, flip sides once it fills
contract RangeOrder is LabStrategy {
    bool internal selling0;
    int24 internal lo;
    int24 internal hi;

    function name() external pure override returns (string memory) {
        return "range orders, never swaps";
    }

    function _onStart() internal override {
        selling0 = true;
        _place();
    }

    function _onBar() internal override {
        (, int24 t) = _spot();
        bool filled = selling0 ? t >= hi : t < lo;
        bool stranded = selling0 ? t < lo - 240 : t >= hi + 240;
        if (!filled && !stranded) return;
        _removeAll();
        if (filled) selling0 = !selling0;
        _place();
    }

    function _place() private {
        (, int24 t) = _spot();
        (uint256 a0, uint256 a1) = _bal();
        if (selling0) {
            lo = _floorTick(t) + 60;
            hi = lo + 120;
            _addRange(lo, hi, a0, 0);
        } else {
            hi = _floorTick(t);
            lo = hi - 120;
            _addRange(lo, hi, 0, a1);
        }
    }
}
