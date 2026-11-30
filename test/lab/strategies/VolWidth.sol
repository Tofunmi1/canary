// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Recenter} from "./Recenter.sol";

// same thing but the width comes from how much price has been moving over the last day
contract VolWidth is Recenter {
    function name() external pure override returns (string memory) {
        return "width follows volatility";
    }

    function _half() internal view override returns (int24) {
        uint256 w = _volTicks(96) * 12;
        if (w < 120) w = 300;
        if (w > 3000) w = 3000;
        return int24(uint24(w));
    }

    function _trigger() internal view override returns (int24) {
        return (hi - lo) / 4;
    }
}
