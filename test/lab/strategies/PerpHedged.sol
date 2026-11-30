// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabStrategy} from "../base/LabStrategy.sol";

// DELTA NEUTRAL with a perp: a +-6% range, and a short as big as the token0 we hold. earns fees and funding,
// pays for the rebalancing. margin is a fifth of the capital
contract PerpHedged is LabStrategy {
    int24 internal mid;

    function name() external pure virtual override returns (string memory) {
        return "range + short perp (delta neutral)";
    }

    function _onStart() internal override {
        _rebalanceWallet(4000); // keep spare token1 for margin
        (, uint256 a1) = _bal();
        (uint256 a0,) = _bal();
        uint256 margin = a1 / 3;
        env.perp.deposit(margin);
        _open(a0, a1 - margin);
        _hedge(0);
    }

    function _onBar() internal override {
        int24 d = _feedTick() - mid;
        if (d < 0) d = -d;
        if (d >= 400) {
            _removeAll();
            _rebalanceWallet(5000);
            (uint256 a0, uint256 a1) = _bal();
            _open(a0, a1);
        }
        _hedge(startValue / 50);
    }

    function _open(uint256 a0, uint256 a1) private {
        (, mid) = _spot();
        _addRange(_floorTick(mid - 600), _floorTick(mid + 600) + 60, a0, a1);
    }

    function _held0() internal view returns (uint256 x) {
        (x,) = _bal();
        for (uint256 i; i < positions.length; ++i) {
            (uint256 a0,) = _amountsFor(positions[i].lo, positions[i].hi, positions[i].L);
            x += a0;
        }
    }

    // keep size = -held token0, trade only when off by more than 'band' (valued in token1)
    function _hedge(uint256 band) private {
        int256 want = -int256(_held0());
        int256 diff = want - env.perp.size() - env.perp.pending();
        if (_in1(uint256(diff < 0 ? -diff : diff), 0, _feedPrice()) > band) env.perp.trade(diff);
    }

    function _onUnwind() internal override {
        _removeAll();
        if (env.perp.size() != 0) env.perp.trade(-env.perp.size());
        // an asynchronous venue wont close inside this call. its open position still counts in the measured value
        if (env.perp.size() == 0 && env.perp.margin() > 0) env.perp.withdraw(uint256(env.perp.margin()));
    }
}
