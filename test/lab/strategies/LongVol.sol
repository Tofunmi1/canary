// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {LabStrategy} from "../base/LabStrategy.sol";
import {LabMath} from "../base/LabMath.sol";

// LONG VOLATILITY (options like): borrow a range, so we owe an LP position instead of owning one, and keep the
// price exposure at zero. big moves pay, quiet weeks bleed premium
contract LongVol is LabStrategy {
    int24 internal mid;

    function name() external pure override returns (string memory) {
        return "borrowed +-3% range, hedged (long vol)";
    }

    function _onStart() internal override {
        (uint256 a0,) = _bal();
        _swap(true, a0, 0);
        (, uint256 cash) = _bal();
        env.vol.deposit(false, cash);
        _borrow();
    }

    function _onBar() internal override {
        int24 d = _feedTick() - mid;
        if (d < 0) d = -d;
        if (d >= 250) {
            _repayAll();
            _borrow();
        }
        _flatten(startValue / 100);
    }

    function _borrow() private {
        (, int24 t) = _spot();
        mid = _floorTick(t);
        // a position worth about 90% of what we started with
        uint160 f = _feedPrice();
        uint256 half = (startValue * 45) / 100;
        uint256 half0 = FullMath.mulDiv(FullMath.mulDiv(half, 1 << 96, f), 1 << 96, f);
        env.vol.borrow(mid - 300, mid + 360, _liqFor(mid - 300, mid + 360, half0, half));
    }

    // make (token0 we have) - (token0 we owe) zero
    function _flatten(uint256 band) private {
        (uint256 w0,) = _bal();
        uint256 owe0;
        for (uint256 i; i < env.vol.loanCount(); ++i) {
            (uint256 a0,) = env.vol.owed(i);
            owe0 += a0;
        }
        int256 net = int256(w0 + env.vol.bal(0)) - int256(owe0);
        uint160 f = _feedPrice();
        if (_in1(uint256(net < 0 ? -net : net), 0, f) <= band) return;
        if (net > 0) {
            uint256 x = uint256(net);
            if (x > env.vol.bal(0)) x = env.vol.bal(0);
            if (x == 0) return;
            env.vol.withdraw(true, x);
            _swap(true, x, 0);
        } else {
            uint256 y = _in1(uint256(-net), 0, f);
            if (y > env.vol.bal(1)) y = env.vol.bal(1);
            env.vol.withdraw(false, y);
            _swap(false, y, 0);
        }
        (uint256 b0, uint256 b1) = _bal();
        if (b0 != 0) env.vol.deposit(true, b0);
        if (b1 != 0) env.vol.deposit(false, b1);
    }

    function _repayAll() private {
        while (env.vol.loanCount() != 0) {
            (uint256 a0, uint256 a1) = env.vol.owed(0);
            uint256 h0 = env.vol.bal(0);
            uint256 h1 = env.vol.bal(1);
            if (h0 < a0) _cover(false, (_in1(a0 - h0, 0, _feedPrice()) * 1015) / 1000 + 1);
            else if (h1 < a1) {
                uint160 f = _feedPrice();
                _cover(true, (FullMath.mulDiv(FullMath.mulDiv(a1 - h1, 1 << 96, f), 1 << 96, f) * 1015) / 1000 + 1);
            }
            env.vol.repay(0);
        }
    }

    // swap part of the account from one token to the other
    function _cover(bool sell0, uint256 amount) private {
        env.vol.withdraw(sell0, amount);
        _swap(sell0, amount, 0);
        (uint256 b0, uint256 b1) = _bal();
        if (b0 != 0) env.vol.deposit(true, b0);
        if (b1 != 0) env.vol.deposit(false, b1);
    }

    function _onUnwind() internal override {
        _repayAll();
        uint256 b0 = env.vol.bal(0);
        uint256 b1 = env.vol.bal(1);
        if (b0 != 0) env.vol.withdraw(true, b0);
        if (b1 != 0) env.vol.withdraw(false, b1);
    }
}
