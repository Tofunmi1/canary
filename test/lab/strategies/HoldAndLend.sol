// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabStrategy} from "../base/LabStrategy.sol";

// keep both tokens, so price moves hit exactly like holding, and lend both for the supply rate. the whole edge is the
// interest minus the gas of getting in and out. it provides NO liquidity: on the recorded days liquidity lost more to
// price moves than it earned in fees (research/fee_vs_lvr.py)
contract HoldAndLend is LabStrategy {
    function name() external pure override returns (string memory) {
        return "hold both, lend both";
    }

    function _onStart() internal override {
        (uint256 a0, uint256 a1) = _bal();
        env.lend.lend(true, a0);
        env.lend.lend(false, a1);
    }

    function _onUnwind() internal override {
        env.lend.redeem(true, env.lend.lent(0));
        env.lend.redeem(false, env.lend.lent(1));
    }
}
