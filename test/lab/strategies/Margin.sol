// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {LabStrategy} from "../base/LabStrategy.sol";

// THE PARTICIPATION MARGIN. Not a guessed shape: the width and the decision come from a closed form.
//
// Belokon & Berezovskiy (arXiv:2610.28863) solve the LP problem as a mean-field game and get, from the fee tier,
// volume, active liquidity and price alone, with nothing fitted:
//
//     sigma_c^2 = 4 f V / (sqrt(q) L)        the volatility at which fees stop paying for the loss
//     s         = sigma / sigma_c            the participation margin
//     w*h       = 8 g s^2 / (1 - s^2)        the half width of the range, in log price
//
// s >= 1 means no width pays and a provider should be out. s < 1 means provide, at width w*. Free entry predicts
// a competitive pool settles at s just below 1, i.e. fees exactly cover the loss and nothing more. Measured on this
// pool (see below and research/peg/RESULTS.md, Result 15) s is ABOVE 1, which says the pool is past free entry:
// LPs here are paid less than the loss their inventory takes, at any width. That is the same statement as Milionis
// et al. (99.99% of LP variance is beta) and Cartea et al. (LPs traded at a significant loss), reached from the
// pool's own books and with nothing fitted.
//
// Note the fee rate drops out. Fees earned per bar are f*V, so
//     sigma_c^2 = 4 h B1 = 4 h f V / (sqrt(q) h L) = 4 * (fees per bar) / (sqrt(q) L),
// and the only things this needs are the pool's own fee growth, its active liquidity and its price. A hook can
// read all three. Nothing here is fitted to a backtest.
//
// PRE-REGISTERED PASS RULE (written before the first run, kept): beat holding on average over the tuning days
// AND beat a full range position. Anything else and the closed form does not transfer to this lab.
//
// RESULT (16 tuning days, $100k, after gas and attacks): mean -0.042% vs hold, -0.015% vs full range,
// 13/16 days above hold, 13/16 above full range, 4 txs/day, 0 attacks, worst day -1.00.
// The pass rule FAILS on the mean and PASSES on the day count. What the numbers say: the gate is right almost every
// day and was run over on two of them (day14, day15), which are the only two days it lost more than 0.02. Those are
// the trending down days, so the failure is the one s cannot see: s measures volatility, not drift, and a range
// entered on a low-s reading still loses to a trend. `MarginAlwaysIn` (gate disabled, same width rule) is -1.102,
// which is the value of the gate itself: it removes 1.06 points a day of loss.

abstract contract MarginBase is LabStrategy {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant Q128 = 1 << 128;
    uint256 internal constant Q96 = 1 << 96;
    // ln(1.0001) = 9.999500033330e-5, in WAD
    uint256 internal constant LN_TICK = 99_995_000_333_300;

    int24 internal lo;
    int24 internal hi;
    bool internal inPool;
    bool internal warm;

    uint256 internal lastG0;
    uint256 internal lastG1;

    // a 32 bar (eight hour) window for the margin. mean sigma^2 over mean fee rate
    uint256 internal constant WINDOW = 32;
    uint256[WINDOW] internal fRing;
    uint256[WINDOW] internal sRing;
    uint256 internal wI;
    uint256 internal nSeen;
    uint256 internal sumFee;
    uint256 internal sumSig;

    // what the rule thought, for the report
    uint256 public nBars;
    uint256 public nOk;
    uint256 public nIn;
    uint256 public lastS2;
    uint256 public maxS2;
    uint256 public minS2;
    uint256 public lastW;

    function _onStart() internal override {
        inPool = false;
        _snap();
    }

    function _onBar() internal override {
        if (history.length < 10) {
            _snap();
            return;
        }
        warm = true;
        ++nBars;
        (uint256 s2, bool ok) = _margin();
        if (ok) {
            ++nOk;
            lastS2 = s2;
            if (s2 > maxS2) maxS2 = s2;
        }

        bool want = inPool;
        if (!ok) {
            want = inPool; // no reading this bar: keep what we have rather than trade on nothing
        } else if (s2 >= upper()) {
            want = false; // above the margin: no width pays
        } else if (s2 <= lower()) {
            want = true; // below it: provide
        }

        if (!want) {
            if (inPool) {
                _removeAll();
                inPool = false;
            }
            _parkAll();
            _snap();
            return;
        }
        if (!inPool) {
            _removeAll();
            lastW = _halfLog(s2);
            _open(lastW);
            inPool = true;
            ++nIn;
        } else {
            (, int24 t) = _spot();
            if (t < lo || t >= hi) {
                _removeAll();
                _open(_halfLog(s2));
            } else {
                _parkAll(); // cash outside the range lends while the position sits
            }
        }
        _snap();
    }

    function _onUnwind() internal override {
        _removeAll();
        _redeemAll();
    }

    // hysteresis, so the gate does not thrash on noise
    function upper() internal view virtual returns (uint256) {
        return 1.05e18;
    }

    function lower() internal view virtual returns (uint256) {
        return 95e16;
    }

    // w*h = 8 g s^2 / (1 - s^2), returned as the half width in log price, WAD
    function _halfLog(uint256 s2) internal view virtual returns (uint256) {
        if (s2 >= WAD) return 0;
        return FullMath.mulDiv(8 * gWad(), s2, WAD - s2);
    }

    // the cost of one rebalance as a fraction of the position: about $8 of gas and conversion on $100k
    function gWad() internal view virtual returns (uint256) {
        return 8e14;
    }

    // ---- the margin, from three observables

    function _margin() internal returns (uint256 s2, bool ok) {
        (uint160 p,) = _spot();
        uint256 L = _othersLiquidity();
        if (L == 0 || p == 0) return (0, false);

        (uint256 g0, uint256 g1) = env.manager.getFeeGrowthGlobals(_pid());
        if (g0 < lastG0 || g1 < lastG1) return (0, false);

        // this bar's fee income for the whole active liquidity, in token1. growth is per unit liquidity,
        // so fees = dgrowth * L, and token0 is worth q token1 each.
        uint256 fee0 = FullMath.mulDiv(g0 - lastG0, L, Q128);
        uint256 fee1 = FullMath.mulDiv(g1 - lastG1, L, Q128);
        uint256 feeValue = FullMath.mulDiv(FullMath.mulDiv(fee0, p, Q96), p, Q96) + fee1;

        // this bar's realised variance from the reference feed, WAD: (tick move * ln 1.0001)^2.
        // a bar with no trade still carries information (zero fees, zero move), so it is recorded, not skipped:
        // skipping quiet bars would leave the window empty on the calm days, which are the interesting ones.
        uint256 n = history.length;
        int256 d = n >= 2 ? int256(history[n - 1]) - int256(history[n - 2]) : int256(0);
        uint256 sig2 = FullMath.mulDiv(uint256(d * d), LN_TICK * LN_TICK, WAD);

        // the window: the paper compares sigma and sigma_c over a period, not within one bar
        if (nSeen >= WINDOW) {
            sumFee -= fRing[wI];
            sumSig -= sRing[wI];
        } else {
            ++nSeen;
        }
        fRing[wI] = feeValue;
        sRing[wI] = sig2;
        sumFee += feeValue;
        sumSig += sig2;
        wI = (wI + 1) % WINDOW;
        if (nSeen < WINDOW) return (0, false);
        if (sumFee == 0) return (0, false);

        // s^2 = mean(sigma^2) / mean(sigma_c^2), and sigma_c^2 = 4 * fees / (sqrt(q) * L) per bar with
        // sqrt(q) = p / Q96. the window size cancels between numerator and denominator:
        //   s2 = (sumSig / W) * p * L / (4 * (sumFee / W) * Q96)
        uint256 a = FullMath.mulDiv(sumSig, p, Q96);
        s2 = FullMath.mulDiv(a, L, 4 * sumFee);

        if (s2 > maxS2) maxS2 = s2;
        if (minS2 == 0 || s2 < minS2) minS2 = s2;
        lastS2 = s2;
        return (s2, true);
    }

    // our own position does not count as competition
    function _othersLiquidity() internal view returns (uint256) {
        uint128 total = _activeLiquidity();
        (, int24 t) = _spot();
        uint256 mine;
        uint256 n = positions.length;
        for (uint256 i; i < n; ++i) {
            Pos memory q = positions[i];
            if (q.lo <= t && t < q.hi) mine += q.L;
        }
        return total > mine ? total - mine : 0;
    }

    // ---- plumbing

    function _snap() internal {
        (uint256 g0, uint256 g1) = env.manager.getFeeGrowthGlobals(_pid());
        lastG0 = g0;
        lastG1 = g1;
    }

    function _open(uint256 halfLog) internal {
        _redeemAll();
        _rebalance();
        (, int24 t) = _spot();
        int24 w = int24(int256(halfLog / LN_TICK)); // log half width -> ticks
        int24 sp = env.key.tickSpacing;
        if (w < sp) w = sp;
        lo = _floorTick(t - w);
        hi = _floorTick(t + w) + sp;
        (uint256 a0, uint256 a1) = _bal();
        _addRange(lo, hi, a0, a1);
    }

    // move the wallet to the 50/50 a centred range wants, but only when the pool is close enough to the feed that
    // the oracle limit cannot refuse. when it is far, open on whatever composition is there: the range still works.
    function _rebalance() internal {
        (uint160 s,) = _spot();
        uint160 f = _feedPrice();
        uint256 dev = s > f
            ? FullMath.mulDiv(s - f, WAD, f)
            : FullMath.mulDiv(f - s, WAD, f);
        if (dev < 5e15) _rebalanceWallet(5000);
    }

    function _parkAll() internal {
        (uint256 a0, uint256 a1) = _bal();
        if (a0 != 0) env.lend.lend(true, a0);
        if (a1 != 0) env.lend.lend(false, a1);
    }

    function _redeemAll() internal {
        uint256 l0 = env.lend.lent(0);
        if (l0 != 0) env.lend.redeem(true, l0);
        uint256 l1 = env.lend.lent(1);
        if (l1 != 0) env.lend.redeem(false, l1);
    }
}

contract Margin is MarginBase {
    function name() external pure override returns (string memory) {
        return "participation margin: own width from the closed form";
    }
}

// the same closed form with the gate relaxed, so the width rule can be judged on its own even when s says stay
// out. if the width rule is right, being in must beat being out at least on average
contract MarginAlwaysIn is MarginBase {
    function name() external pure override returns (string memory) {
        return "participation margin width, always in";
    }

    function upper() internal view override returns (uint256) {
        return 1e30;
    }
}
