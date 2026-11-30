// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabStrategy} from "../base/LabStrategy.sol";

// the two things everything gets compared with

contract Hold is LabStrategy {
    function name() external pure override returns (string memory) {
        return "hold";
    }
}

contract FullRange is LabStrategy {
    function name() external pure override returns (string memory) {
        return "full range, never touched";
    }

    function _onStart() internal override {
        (uint256 a0, uint256 a1) = _bal();
        _addRange(-887_220, 887_220, a0, a1);
    }
}
