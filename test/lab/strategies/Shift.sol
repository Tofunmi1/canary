// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabStrategy} from "../base/LabStrategy.sol";

// THE SHIFTED RANGE. The other structural idea in Fluid DEX (Instadapp): a pool's range and centre
// price do not jump, they *shift linearly over a configured duration* (`shift.sol`, `updateRangePercents`,
// `updateCenterPriceAddress(percent, time)`). Governance names a target and the pool walks to it.
//
// The reason that is not the same as recentring: Recenter treats every price move as permanent — remove
// at the old price, add at the new one, and book the difference as loss. A shifted range only accepts a
// fraction of each move per bar, so a move that reverses costs almost nothing, and a move that persists
// is followed with a lag. This file tests that idea on its own: the centre walks toward spot by a fixed
// fraction each bar, and nothing else differs from `PegAnchor.Spot`.
//
// PRE-REGISTERED PASS RULE, written before the run:
//   pass if   a shifted centre beats Recenter on the mean, AND beats holding
//   and       the improvement is monotone in the shift speed (slower is not worse, or faster is not worse,
//             but the ordering must not be flat noise)
// A pass means "how fast the range is allowed to move" is a real parameter worth exposing. A fail means the
// only thing the shift buys is fewer trades, which the numbers would show as a straight line through hold.

abstract contract DampedBase is LabStrategy {
    int24 internal lo;
    int24 internal hi;
    int24 internal centre;

    // move this fraction of the gap each bar: centre += (spot - centre) / k
    function _k() internal view virtual returns (int24);

    function _onStart() internal override {
        (, int24 t) = _spot();
        centre = t;
        _open();
    }

    function _onBar() internal override {
        (, int24 t) = _spot();
        int24 k = _k();
        centre = centre + (t - centre) / k;
        int24 mid = (lo + hi) / 2;
        int24 d = centre > mid ? centre - mid : mid - centre;
        if (d < 300 / 2) return; // move only when the walked centre has left the middle half of the range
        _removeAll();
        _open();
    }

    function _open() internal {
        _redeem();
        (uint160 s,) = _spot();
        uint160 f = _feedPrice();
        uint256 dev = s > f ? s - f : f - s;
        if (dev * 200 < f) _rebalanceWallet(5000); // only swap when the pool is within 0.5% of the feed
        int24 half = 300;
        lo = _floorTick(centre - half);
        hi = _floorTick(centre + half) + env.key.tickSpacing;
        (uint256 a0, uint256 a1) = _bal();
        _addRange(lo, hi, a0, a1);
    }

    function _redeem() internal {
        uint256 l0 = env.lend.lent(0);
        if (l0 != 0) env.lend.redeem(true, l0);
        uint256 l1 = env.lend.lent(1);
        if (l1 != 0) env.lend.redeem(false, l1);
    }
}

// fast: half the gap every bar, i.e. close to a full recentre
contract ShiftFast is DampedBase {
    function name() external pure override returns (string memory) {
        return "shifted range, centre walks 1/2 of the gap per bar";
    }

    function _k() internal pure override returns (int24) {
        return 2;
    }
}

contract ShiftSlow is DampedBase {
    function name() external pure override returns (string memory) {
        return "shifted range, centre walks 1/8 of the gap per bar";
    }

    function _k() internal pure override returns (int24) {
        return 8;
    }
}

// the limit case: a centre that never moves, which is Peg at the starting price rather than at the feed
contract ShiftNever is DampedBase {
    function name() external pure override returns (string memory) {
        return "shifted range, centre never moves";
    }

    function _k() internal pure override returns (int24) {
        return type(int24).max;
    }
}
