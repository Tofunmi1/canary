// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabStrategy} from "../base/LabStrategy.sol";

// three stacked ranges, half the money closest to the price
contract Ladder is LabStrategy {
    int24 internal mid;

    function name() external pure override returns (string memory) {
        return "ladder, 3 stacked ranges";
    }

    function _onStart() internal override {
        _open();
    }

    function _onBar() internal override {
        int24 d = _feedTick() - mid;
        if (d < 0) d = -d;
        if (d < 300) return;
        _removeAll();
        _open();
    }

    function _open() internal {
        _rebalanceWallet(5000);
        (, mid) = _spot();
        (uint256 a0, uint256 a1) = _bal();
        _leg(180, a0 / 2, a1 / 2);
        _leg(600, (a0 * 3) / 10, (a1 * 3) / 10);
        _leg(1800, a0 / 5, a1 / 5);
    }

    function _leg(int24 half, uint256 a0, uint256 a1) private {
        _addRange(_floorTick(mid - half), _floorTick(mid + half) + 60, a0, a1);
    }
}
