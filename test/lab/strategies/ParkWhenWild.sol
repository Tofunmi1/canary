// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Recenter} from "./Recenter.sol";

// YIELD: a following range in calm markets, everything lent out when price gets wild
contract ParkWhenWild is Recenter {
    bool internal parked;

    function name() external pure override returns (string memory) {
        return "range, lends it all when wild";
    }

    function _onBar() internal override {
        uint256 v = _volTicks(96);
        if (!parked && v > 45) {
            parked = true;
            _removeAll();
            (uint256 a0, uint256 a1) = _bal();
            env.lend.lend(true, a0);
            env.lend.lend(false, a1);
        } else if (parked && v < 30) {
            parked = false;
            _redeem();
            _open();
        } else if (!parked) {
            super._onBar();
        }
    }

    function _redeem() private {
        env.lend.redeem(true, env.lend.lent(0));
        env.lend.redeem(false, env.lend.lent(1));
    }

    function _onUnwind() internal override {
        _removeAll();
        _redeem();
    }
}
