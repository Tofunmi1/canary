// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {LabStrategy} from "../base/LabStrategy.sol";

// DELTA NEUTRAL by borrowing: turn everything into token1, post it, BORROW the token0 the range needs.
// the debt is the short
contract BorrowHedged is LabStrategy {
    int24 internal mid;

    function name() external pure override returns (string memory) {
        return "range on borrowed token0 (delta neutral)";
    }

    function _onStart() internal override {
        _open();
    }

    function _onBar() internal override {
        int256 net = _net0();
        uint256 off = _in1(uint256(net < 0 ? -net : net), 0, _feedPrice());
        int24 d = _feedTick() - mid;
        if (d < 0) d = -d;
        if (off < (startValue * 75) / 1000 && d < 400) return;
        _close();
        _open();
    }

    function _open() private {
        (uint256 a0,) = _bal();
        _swap(true, a0, 0);
        (, uint256 cash) = _bal();
        uint256 collateral = (cash * 6) / 10;
        env.lend.supplyCollateral(false, collateral);
        uint256 spare = cash - collateral;
        uint160 f = _feedPrice();
        // token0 worth as much as the spare token1
        uint256 borrow0 = _token0For(spare, f);
        env.lend.borrow(true, borrow0);
        (, mid) = _spot();
        _addRange(_floorTick(mid - 600), _floorTick(mid + 600) + 60, borrow0, spare);
    }

    // how much token0 is worth `v1` of token1
    function _token0For(uint256 v1, uint160 f) private pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(v1, 1 << 96, f), 1 << 96, f);
    }

    function _net0() private view returns (int256 x) {
        (uint256 a0,) = _bal();
        x = int256(a0) - int256(env.lend.debt(0));
        for (uint256 i; i < positions.length; ++i) {
            (uint256 p0,) = _amountsFor(positions[i].lo, positions[i].hi, positions[i].L);
            x += int256(p0);
        }
    }

    function _close() private {
        _removeAll();
        // after a sharp move the wallet alone cant buy the whole debt back. repay what we can, take back the
        // collateral that frees, buy more
        for (uint256 i; i < 4; ++i) {
            (uint256 a0, uint256 a1) = _bal();
            env.lend.repay(true, a0);
            uint256 owe = env.lend.debt(0);
            if (owe == 0) break;
            uint256 need = (_in1(owe, 0, _feedPrice()) * 1015) / 1000 + 1;
            if (need > a1) {
                _freeCollateral(need - a1);
                (, a1) = _bal();
            }
            _swap(false, need < a1 ? need : a1, 0);
        }
        (uint256 left,) = _bal();
        env.lend.repay(true, left);
        if (env.lend.debt(0) == 0) env.lend.withdrawCollateral(false, env.lend.coll(1));
    }

    // take out up to `want` of collateral, as far as the loan left allows
    function _freeCollateral(uint256 want) private {
        (uint256 limit,, uint256 owed) = env.lend.health();
        if (limit <= owed) return;
        uint256 coll = env.lend.coll(1);
        uint256 spare = (coll * (limit - owed)) / limit;
        env.lend.withdrawCollateral(false, ((want < spare ? want : spare) * 999) / 1000);
    }

    function _onUnwind() internal override {
        _close();
    }
}
