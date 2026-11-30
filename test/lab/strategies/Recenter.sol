// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabStrategy} from "../base/LabStrategy.sol";

// one range that follows the price. override _half / _trigger to try other settings
contract Recenter is LabStrategy {
    int24 internal lo;
    int24 internal hi;

    function name() external pure virtual override returns (string memory) {
        return "recenter +-3%, moves at 1.5%";
    }

    function _half() internal view virtual returns (int24) {
        return 300;
    }

    function _trigger() internal view virtual returns (int24) {
        return 150;
    }

    function _onStart() internal override {
        _open();
    }

    function _onBar() internal virtual override {
        int24 mid = (lo + hi) / 2;
        int24 t = _feedTick();
        int24 d = t > mid ? t - mid : mid - t;
        if (d < _trigger()) return;
        _removeAll();
        _open();
    }

    function _open() internal {
        _rebalanceWallet(5000);
        (, int24 t) = _spot();
        int24 half = _half();
        lo = _floorTick(t - half);
        hi = _floorTick(t + half) + 60;
        (uint256 a0, uint256 a1) = _bal();
        _addRange(lo, hi, a0, a1);
    }
}
