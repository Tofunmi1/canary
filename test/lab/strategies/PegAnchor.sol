// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabStrategy} from "../base/LabStrategy.sol";

// PEG-ANCHORED RANGE. The one structural idea taken from Fluid DEX (Instadapp): a Fluid pool's curve is
// defined around a *center price* that is an exogenous reference (their `ICenterPrice` hook, e.g. the
// wstETH -> ETH rate), not around spot. The pool's range sits on the peg and the market price moves
// inside it. Every family in this lab so far centres on `_spot()`: it follows the price. That is not the
// same trade.
//
// Why it should matter. Re-centring on spot means every move is accepted as permanent: you remove at the
// old price, add at the new one, and pay the difference. Centring on a reference means a move is treated
// as a deviation that will come back. If spot mean-reverts around the reference, the peg-anchored range
// earns the fee on the excursions and keeps the inventory; if the reference is wrong or slow, it is
// strictly worse, because you are holding a position against a trend with no way to follow it.
//
// This is a controlled A/B: the only difference between `Peg` and `Spot` below is which tick the range is
// centred on. Width and trigger are identical, so whatever the difference is, it is the centre.
//
// PRE-REGISTERED PASS RULE, written before the run:
//   pass if   Peg >= Spot on the mean, by more than gas
//       and   Peg > HoldAndLend
// A pass means the centre of the range is worth something on this data and should be part of the product.
// A fail means the pool's own price is the better estimate of where the price belongs, and the whole
// peg-anchor line is closed.

abstract contract AnchorBase is LabStrategy {
    int24 internal lo;
    int24 internal hi;

    // which tick the range is built around. this is the entire experiment.
    function _centreTick() internal view virtual returns (int24);
    function _half() internal view virtual returns (int24);

    function _onStart() internal override {
        _open();
    }

    function _onBar() internal virtual override {
        int24 mid = (lo + hi) / 2;
        int24 t = _centreTick();
        int24 d = t > mid ? t - mid : mid - t;
        int24 trig = _half() / 2; // move when the centre is a quarter range away, as Recenter does
        if (d < trig) return;
        _removeAll();
        _open();
    }

    function _open() internal {
        _redeem();
        _rebalanceSoft();
        int24 c = _centreTick();
        int24 half = _half();
        lo = _floorTick(c - half);
        hi = _floorTick(c + half) + env.key.tickSpacing;
        (uint256 a0, uint256 a1) = _bal();
        _addRange(lo, hi, a0, a1);
    }

    // the composition the range wants is 50/50 in value at the centre. swap toward it, but only when the pool
    // and the feed agree closely enough that the oracle limit cannot refuse the swap.
    function _rebalanceSoft() internal {
        (uint160 s,) = _spot();
        uint160 f = _feedPrice();
        uint256 dev = s > f ? s - f : f - s;
        if (dev * 200 < f) _rebalanceWallet(5000); // within 0.5%
    }

    function _redeem() internal {
        uint256 l0 = env.lend.lent(0);
        if (l0 != 0) env.lend.redeem(true, l0);
        uint256 l1 = env.lend.lent(1);
        if (l1 != 0) env.lend.redeem(false, l1);
    }
}

// the treatment: range centred on the reference feed
contract Peg is AnchorBase {
    function name() external pure override returns (string memory) {
        return "range centred on the feed, +-3%";
    }

    function _centreTick() internal view override returns (int24) {
        return _feedTick();
    }

    function _half() internal view override returns (int24) {
        return 300;
    }
}

// the control: identical code, range centred on the pool's own price
contract Spot is AnchorBase {
    function name() external pure override returns (string memory) {
        return "range centred on spot, +-3%";
    }

    function _centreTick() internal view override returns (int24) {
        (, int24 t) = _spot();
        return t;
    }

    function _half() internal view override returns (int24) {
        return 300;
    }
}

// wide variants, so a difference cannot be blamed on the width
contract PegWide is AnchorBase {
    function name() external pure override returns (string memory) {
        return "range centred on the feed, +-6%";
    }

    function _centreTick() internal view override returns (int24) {
        return _feedTick();
    }

    function _half() internal view override returns (int24) {
        return 600;
    }
}

contract SpotWide is AnchorBase {
    function name() external pure override returns (string memory) {
        return "range centred on spot, +-6%";
    }

    function _centreTick() internal view override returns (int24) {
        (, int24 t) = _spot();
        return t;
    }

    function _half() internal view override returns (int24) {
        return 600;
    }
}
