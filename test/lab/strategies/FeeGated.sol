// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {LabStrategy} from "../base/LabStrategy.sol";

// FEE GATE. The rule, written before the run:
//
//   Be a liquidity provider ONLY while providing liquidity has recently paid, measured on our own money.
//   Otherwise hold both tokens and lend them.
//
// This is the one family the research left open. Everything else tested a SHAPE (width, recentring, trend, volatility,
// range orders) and lost; this one tests SELECTION IN TIME. The pool's fee budget is fixed by its own fee tier and
// volume (Y0 in budget.json), so the only lever left is to sit out the periods where price moves cost more than fees
// earn. fee_vs_lvr.py measured fees / LVR = 0.55 at a flat 5bp fee, i.e. liquidity loses on average -- which is why
// HoldAndLend is the only thing in the lab with a positive number. This strategy asks whether the 0.55 is an average
// of good periods and bad ones, and whether they can be told apart early enough to be worth switching.
//
// HOW IT MEASURES, with nothing but what a real hook can see (no look-ahead, no external data):
//   every bar, compare what we are worth with what we would be worth if the tokens we held at the END of the last bar
//   had simply been held through this one. That difference is fees earned minus divergence loss, in token1:
//
//       net   = V(now) - value_at_now(amounts at end of last bar)
//       ratio = net / (value that was deployed in the pool at the end of last bar)
//
//   ratio is scale free, so the signal from a small probe is the same as from the whole position.
//   A PROBE of 10% of the money always stays in the pool. Without it there is no measurement while sitting out, and
//   the gate would have to guess. The other 90% follows the gate.
//
// THE RULE (fixed now):
//   window = the last 8 bars (2 hours at 15 minute bars), summed, in WAD of deployed value
//   sum > +0.004  -> be fully in the pool
//   sum < -0.004  -> be out, probe only, the rest lent
//   in between    -> keep what we have (hysteresis, so it does not thrash on noise)
//   re-place the range when the feed has moved 150 ticks (1.5%), as Recenter does
//
// PASS would be: beats holding on average over the tuning days AND beats a full range position. Anything less and
// "selection in time" is closed like the rest.
abstract contract FeeGatedBase is LabStrategy {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant PROBE_BPS = 1000; // 10% always working, so we can always measure
    uint256 internal constant HYST = 4e15; // +-0.4% of deployed value, summed over the window

    int24 internal lo;
    int24 internal hi;

    // rolling window of per-bar ratios
    int256[8] internal win;
    uint256 internal n;
    uint256 internal head;
    bool internal full = true; // start working: the first window has to see real fees to say anything
    uint256 public barsIn;
    uint256 public barsOut;

    // end of last bar
    uint256 internal lastA0;
    uint256 internal lastA1;
    uint256 internal lastDeployed;

    // the shape being gated. +-3% by default, as Recenter; FeeGatedWide overrides it with full range
    function _band(int24 t) internal view virtual returns (int24, int24) {
        return (_floorTick(t - 300), _floorTick(t + 300) + 60);
    }

    // whether a price move makes the range worth re-placing. full range never needs it
    function _replaceOnMove() internal view virtual returns (bool) {
        return true;
    }

    function _onStart() internal override {
        _open(full ? 10_000 : PROBE_BPS);
        _snapshot();
    }

    function _onBar() internal override {
        _measure();
        bool want = _decide();
        int24 mid = (lo + hi) / 2;
        int24 t = _feedTick();
        int24 d = t > mid ? t - mid : mid - t;
        if (want != full) {
            full = want;
            _open(full ? 10_000 : PROBE_BPS);
        } else if (d >= 150 && _replaceOnMove()) {
            _open(full ? 10_000 : PROBE_BPS);
        }
        if (full) ++barsIn;
        else ++barsOut;
        _snapshot();
    }

    function _onUnwind() internal override {
        _removeAll();
        _redeemAll();
    }

    // ---- measurement

    function _measure() internal {
        if (n == 0 && lastA0 == 0 && lastA1 == 0) return; // nothing held yet
        uint160 p = _feedPrice();
        uint256 v = _value(p);
        uint256 hold = _in1(lastA0, lastA1, p);
        int256 net = int256(v) - int256(hold);
        int256 r = lastDeployed == 0 ? int256(0) : (net * int256(WAD)) / int256(lastDeployed);
        win[head] = r;
        head = (head + 1) % 8;
        if (n < 8) ++n;
    }

    function _decide() internal view returns (bool) {
        if (n < 8) return full; // not enough evidence yet: carry on
        int256 s;
        for (uint256 i; i < 8; ++i) s += win[i];
        if (s > int256(HYST)) return true;
        if (s < -int256(HYST)) return false;
        return full;
    }

    function _snapshot() internal {
        uint160 p = _feedPrice();
        (uint256 b0, uint256 b1) = _bal();
        lastA0 = b0 + env.lend.lent(0);
        lastA1 = b1 + env.lend.lent(1);
        lastDeployed = _posVal(p);
        uint256 n_ = positions.length;
        for (uint256 i; i < n_; ++i) {
            Pos memory q = positions[i];
            (uint256 a0, uint256 a1) = _amountsFor(q.lo, q.hi, q.L);
            lastA0 += a0;
            lastA1 += a1;
        }
    }

    function _value(uint160 p) internal view returns (uint256) {
        (uint256 b0, uint256 b1) = _bal();
        return _in1(b0 + env.lend.lent(0), b1 + env.lend.lent(1), p) + _posVal(p);
    }

    function _posVal(uint160 p) internal view returns (uint256 v) {
        uint256 n_ = positions.length;
        for (uint256 i; i < n_; ++i) {
            Pos memory q = positions[i];
            (uint256 a0, uint256 a1) = _amountsFor(q.lo, q.hi, q.L);
            v += _in1(a0, a1, p);
        }
    }

    // ---- acting

    function _open(uint256 bps) internal {
        _removeAll();
        _redeemAll();
        _rebalanceWallet(5000);
        (uint256 a0, uint256 a1) = _bal();
        (uint160 p, int24 t) = _spot();
        uint256 v = _in1(a0, a1, p);
        if (v == 0) return;
        uint256 use0 = (a0 * bps) / 10_000;
        uint256 use1 = (a1 * bps) / 10_000;
        (lo, hi) = _band(t);
        _addRange(lo, hi, use0, use1);
        (uint256 r0, uint256 r1) = _bal();
        env.lend.lend(true, r0);
        env.lend.lend(false, r1);
    }

    function _redeemAll() internal {
        uint256 l0 = env.lend.lent(0);
        if (l0 != 0) env.lend.redeem(true, l0);
        uint256 l1 = env.lend.lent(1);
        if (l1 != 0) env.lend.redeem(false, l1);
    }
}

contract FeeGated is FeeGatedBase {
    function name() external pure override returns (string memory) {
        return "fee gate: in only while fees beat divergence";
    }
}

// Same gate, same 8 bar window, same +-0.4% hysteresis. The only change is the SHAPE being gated: full range instead
// of +-3%. Written before the run, because full range is the least lossy shape in the lab (-0.026%/day vs hold) while
// +-3% recentring is -0.378. If the gate has real signal it should show up better on a shape that is already near
// break-even. If it does not, the gate is not the problem and neither is the shape: liquidity on this pool is simply
// not paid for what it risks.
contract FeeGatedWide is FeeGatedBase {
    function name() external pure override returns (string memory) {
        return "fee gate on full range";
    }

    function _band(int24) internal view override returns (int24, int24) {
        int24 sp = env.key.tickSpacing;
        return (_floorTick(TickMath.MIN_TICK + sp), _floorTick(TickMath.MAX_TICK - sp) + sp);
    }

    function _replaceOnMove() internal pure override returns (bool) {
        return false; // full range is the same range wherever the price goes
    }
}
