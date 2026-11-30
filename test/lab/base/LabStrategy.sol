// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "v4-core/libraries/TransientStateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {BitMath} from "v4-core/libraries/BitMath.sol";
import {Liq} from "../../../src/lib/Liq.sol";
import {LabMath} from "./LabMath.sol";

import {LabTok, LabFeed} from "./LabTok.sol";
import {LabLend} from "../venues/LabLend.sol";
import {LabPerp} from "../venues/LabPerp.sol";
import {LabVol} from "../venues/LabVol.sol";

struct Env {
    IPoolManager manager;
    PoolKey key;
    LabTok t0;
    LabTok t1;
    LabFeed feed;
    LabLend lend; // borrow / short / leverage
    LabPerp perp; // outside perp with funding
    LabVol vol; // borrowed liquidity: long gamma
    address hook; // the pool's hook, it forwards swaps to you
}

// the base every strategy extends. the strategy OWNS its tokens and may do anything with them: any call on the real
// PoolManager, any venue, anything you deploy yourself. the lab only ever asks two things:
//   onBar()   do whatever you do, once per bar
//   unwind()  get everything back into token0 and token1 held by this contract (that is how you get measured)
//
// optional: beforeSwap / afterSwap to act around other peoples swaps, including filling them yourself
abstract contract LabStrategy is IUnlockCallback {
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    struct Pos {
        int24 lo;
        int24 hi;
        uint128 L;
    }

    // what you want to do about a swap that is about to happen
    struct SwapPlan {
        uint24 fee; // 0 = leave the pool fee, else the fee this swap pays (pips)
        uint256 fillIn; // exact input swaps only: how much of the input you take yourself...
        uint256 fillOut; // ...and how much output you hand over for it. 0,0 = let the pool do it all
    }

    Env internal env;
    address internal lab;
    Pos[] internal positions; // kept by lp(), so the default unwind can find them
    uint256 internal capital0; // what you were given, set before _onStart. size things off these, never off
    uint256 internal capital1; // fixed numbers: the lab hands out real token units
    uint256 internal startValue; // both, in token1, at the oracle
    uint256 public lpOps; // for the report
    uint256 public fees0; // fees collected through _lp
    uint256 public fees1;
    int24[] internal history;
    bool private inUnlock;

    error OnlyLab();
    error OnlyHook();
    error PoolOffOracle();

    modifier onlyLab() {
        if (msg.sender != lab) revert OnlyLab();
        _;
    }

    function init(Env calldata e) external {
        require(lab == address(0));
        lab = msg.sender;
        env = e;
        address[3] memory spenders = [address(e.lend), address(e.perp), address(e.vol)];
        for (uint256 i; i < 3; ++i) {
            e.t0.approve(spenders[i], type(uint256).max);
            e.t1.approve(spenders[i], type(uint256).max);
        }
    }

    // ================================================================ what the lab calls

    function start() external onlyLab {
        _record();
        (capital0, capital1) = _bal();
        startValue = _in1(capital0, capital1, _feedPrice());
        _onStart();
    }

    function bar() external onlyLab {
        _record();
        _onBar();
    }

    function unwind() external onlyLab {
        _onUnwind();
    }

    function hookBeforeSwap(address sender, IPoolManager.SwapParams calldata p) external returns (SwapPlan memory plan) {
        if (msg.sender != env.hook) revert OnlyHook();
        inUnlock = true; // the manager is already open, helpers must not open it again
        plan = _beforeSwap(sender, p);
        _squareSelf();
        inUnlock = false;
    }

    function hookAfterSwap(address sender, IPoolManager.SwapParams calldata p, BalanceDelta d) external {
        if (msg.sender != env.hook) revert OnlyHook();
        inUnlock = true;
        _afterSwap(sender, p, d);
        _squareSelf();
        inUnlock = false;
    }

    // the hook asks for the output of a fill you offered
    function hookPay(Currency c, uint256 amount) external {
        if (msg.sender != env.hook) revert OnlyHook();
        LabTok(Currency.unwrap(c)).transfer(address(env.manager), amount);
    }

    // ================================================================ what you override

    function name() external view virtual returns (string memory);

    // true = the lab shows you every swap (_beforeSwap / _afterSwap)
    function usesSwapHooks() external view virtual returns (bool) {
        return false;
    }
    function _onStart() internal virtual {}
    function _onBar() internal virtual {}

    // default: pull every position opened through lp(). if you use a venue, close it here too
    function _onUnwind() internal virtual {
        _removeAll();
    }

    function _beforeSwap(address, IPoolManager.SwapParams calldata) internal virtual returns (SwapPlan memory) {}
    function _afterSwap(address, IPoolManager.SwapParams calldata, BalanceDelta) internal virtual {}

    // for anything atomic or flash style: call _atomic(data) and do the work here with the manager open
    function _onAtomic(bytes memory) internal virtual {}

    // ================================================================ pool toolkit (raw manager access works too)

    function _pid() internal view returns (PoolId) {
        return env.key.toId();
    }

    function _spot() internal view returns (uint160 p, int24 tick) {
        (p, tick,,) = env.manager.getSlot0(_pid());
    }

    function _feedPrice() internal view returns (uint160) {
        return env.feed.sqrtP();
    }

    function _feedTick() internal view returns (int24) {
        return TickMath.getTickAtSqrtPrice(env.feed.sqrtP());
    }

    // ---- tick level mechanics. anything else: StateLibrary on env.manager

    function _activeLiquidity() internal view returns (uint128) {
        return env.manager.getLiquidity(_pid());
    }

    function _tickLiquidity(int24 tick) internal view returns (uint128 gross, int128 net) {
        return env.manager.getTickLiquidity(_pid(), tick);
    }

    function _feeGrowthInside(int24 lo, int24 hi) internal view returns (uint256, uint256) {
        return env.manager.getFeeGrowthInside(_pid(), lo, hi);
    }

    // fees waiting on one of your own toolkit positions
    function _pendingFees(int24 lo, int24 hi) internal view returns (uint256 f0, uint256 f1) {
        (uint128 L, uint256 last0, uint256 last1) = env.manager.getPositionInfo(_pid(), address(this), lo, hi, 0);
        (uint256 g0, uint256 g1) = _feeGrowthInside(lo, hi);
        unchecked {
            f0 = FullMath.mulDiv(g0 - last0, L, 1 << 128);
            f1 = FullMath.mulDiv(g1 - last1, L, 1 << 128);
        }
    }

    // tokens behind L on a range, at the pool price
    function _amountsFor(int24 lo, int24 hi, uint128 L) internal view returns (uint256, uint256) {
        (uint160 p,) = _spot();
        return LabMath.amountsAt(p, lo, hi, L);
    }

    // the next initialised tick, walking the bitmap. up = strictly above `tick`. at most `words` words away
    function _nextTick(int24 tick, bool up, uint256 words) internal view returns (int24 next, bool found) {
        int24 sp = env.key.tickSpacing;
        int24 c = _floorTick(tick) / sp + (up ? int24(1) : int24(0));
        for (uint256 w; w <= words; ++w) {
            int16 word = int16(c >> 8);
            uint8 bit = uint8(uint24(c & 255));
            uint256 map = env.manager.getTickBitmap(_pid(), word);
            map &= up ? ~((uint256(1) << bit) - 1) : (bit == 255 ? type(uint256).max : (uint256(1) << (uint256(bit) + 1)) - 1);
            if (map != 0) {
                uint8 hit = up ? BitMath.leastSignificantBit(map) : BitMath.mostSignificantBit(map);
                return ((int24(word) * 256 + int24(uint24(hit))) * sp, true);
            }
            c = up ? (int24(word) + 1) * 256 : int24(word) * 256 - 1;
        }
    }

    function _donate(uint256 a0, uint256 a1) internal {
        if (!inUnlock) {
            env.manager.unlock(abi.encode(uint8(3), abi.encode(a0, a1)));
            return;
        }
        env.manager.donate(env.key, a0, a1, "");
    }

    // ---- price memory: the feed tick at every bar so far, newest last

    function _record() private {
        history.push(_feedTick());
    }

    function _meanTick(uint256 bars) internal view returns (int24) {
        uint256 n = history.length;
        if (bars > n) bars = n;
        int256 sum;
        for (uint256 i = n - bars; i < n; ++i) sum += history[i];
        return int24(sum / int256(bars));
    }

    // how far the feed typically moved per bar lately, in ticks (root mean square)
    function _volTicks(uint256 bars) internal view returns (uint256) {
        uint256 n = history.length;
        if (n < 2) return 0;
        if (bars > n - 1) bars = n - 1;
        uint256 sum;
        for (uint256 i = n - bars; i < n; ++i) {
            int256 d = int256(history[i]) - history[i - 1];
            sum += uint256(d * d);
        }
        return _sqrt(sum / bars);
    }

    function _sqrt(uint256 x) internal pure returns (uint256 r) {
        if (x == 0) return 0;
        r = x;
        uint256 y = (x + 1) / 2;
        while (y < r) {
            r = y;
            y = (x / y + y) / 2;
        }
    }

    function _bal() internal view returns (uint256, uint256) {
        return (env.t0.balanceOf(address(this)), env.t1.balanceOf(address(this)));
    }

    // token0 + token1 as token1 at a price
    function _in1(uint256 a0, uint256 a1, uint160 p) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, p, 1 << 96), p, 1 << 96) + a1;
    }

    function _floorTick(int24 t) internal view returns (int24) {
        int24 sp = env.key.tickSpacing;
        int24 q = t / sp;
        if (t < 0 && t % sp != 0) q -= 1;
        return q * sp;
    }

    function _liqFor(int24 lo, int24 hi, uint256 a0, uint256 a1) internal view returns (uint128) {
        (uint160 p,) = _spot();
        return uint128((uint256(Liq.forAmounts(p, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), a0, a1)) * 999) / 1000);
    }

    // add (+) or remove (-) liquidity. returns what moved, fees included. dL = 0 collects fees
    function _lp(int24 lo, int24 hi, int256 dL) internal returns (BalanceDelta d) {
        if (!inUnlock) return abi.decode(env.manager.unlock(abi.encode(uint8(0), abi.encode(lo, hi, dL))), (BalanceDelta));
        BalanceDelta f;
        (d, f) = env.manager.modifyLiquidity(env.key, IPoolManager.ModifyLiquidityParams(lo, hi, dL, 0), "");
        fees0 += uint128(f.amount0());
        fees1 += uint128(f.amount1());
        ++lpOps;
        _track(lo, hi, dL);
    }

    // exact input swap against the pool. limit 0 = no limit
    function _swap(bool zeroForOne, uint256 amountIn, uint160 limit) internal returns (BalanceDelta d) {
        if (amountIn == 0) return d;
        if (!inUnlock) return abi.decode(env.manager.unlock(abi.encode(uint8(1), abi.encode(zeroForOne, amountIn, limit))), (BalanceDelta));
        if (limit == 0) limit = zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        d = env.manager.swap(env.key, IPoolManager.SwapParams(zeroForOne, -int256(amountIn), limit), "");
    }

    // how far from the oracle _rebalanceWallet will trade. 0 = trade at whatever price is there (dont)
    function _slippageBps() internal view virtual returns (uint256) {
        return 100;
    }

    // a price limit that far from the oracle. reverts if the pool is already past it
    function _oracleLimit(bool zeroForOne, uint256 bps) internal view returns (uint160) {
        if (bps == 0) return 0;
        uint256 f = _feedPrice();
        // half the bps on the square root is about bps on the price
        uint160 limit = uint160(zeroForOne ? (f * (20_000 - bps)) / 20_000 : (f * (20_000 + bps)) / 20_000);
        (uint160 p,) = _spot();
        if (zeroForOne ? p <= limit : p >= limit) revert PoolOffOracle();
        return limit;
    }

    // trade until token0 is `bps` of the wallet's value
    function _rebalanceWallet(uint256 bps) internal {
        (uint256 a0, uint256 a1) = _bal();
        (uint160 p,) = _spot();
        uint256 v0 = _in1(a0, 0, p);
        uint256 want = ((v0 + a1) * bps) / 10_000;
        if (v0 > want + (v0 + a1) / 200) _swap(true, (a0 * (v0 - want)) / v0, _oracleLimit(true, _slippageBps()));
        else if (want > v0 + (v0 + a1) / 200) _swap(false, want - v0, _oracleLimit(false, _slippageBps()));
    }

    // put (a0, a1) on a range, as much as they buy
    function _addRange(int24 lo, int24 hi, uint256 a0, uint256 a1) internal {
        uint128 L = _liqFor(lo, hi, a0, a1);
        if (L != 0) _lp(lo, hi, int256(uint256(L)));
    }

    function _removeAll() internal {
        while (positions.length != 0) {
            Pos memory q = positions[positions.length - 1];
            _lp(q.lo, q.hi, -int256(uint256(q.L)));
        }
    }

    function _atomic(bytes memory data) internal {
        env.manager.unlock(abi.encode(uint8(2), data));
    }

    function _track(int24 lo, int24 hi, int256 dL) private {
        uint256 n = positions.length;
        for (uint256 i; i < n; ++i) {
            Pos storage q = positions[i];
            if (q.lo != lo || q.hi != hi) continue;
            q.L = uint128(uint256(int256(uint256(q.L)) + dL));
            if (q.L == 0) {
                positions[i] = positions[n - 1];
                positions.pop();
            }
            return;
        }
        if (dL > 0) positions.push(Pos(lo, hi, uint128(uint256(dL))));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory out) {
        require(msg.sender == address(env.manager));
        (uint8 kind, bytes memory a) = abi.decode(raw, (uint8, bytes));
        inUnlock = true;
        if (kind == 0) {
            (int24 lo, int24 hi, int256 dL) = abi.decode(a, (int24, int24, int256));
            out = abi.encode(_lp(lo, hi, dL));
        } else if (kind == 1) {
            (bool z, uint256 amt, uint160 lim) = abi.decode(a, (bool, uint256, uint160));
            out = abi.encode(_swap(z, amt, lim));
        } else if (kind == 3) {
            (uint256 d0, uint256 d1) = abi.decode(a, (uint256, uint256));
            _donate(d0, d1);
        } else {
            _onAtomic(a);
        }
        _squareSelf();
        inUnlock = false;
    }

    // pay what we owe the manager, take what it owes us
    function _squareSelf() internal {
        _one(env.key.currency0);
        _one(env.key.currency1);
    }

    function _one(Currency c) private {
        int256 d = env.manager.currencyDelta(address(this), c);
        if (d > 0) {
            env.manager.take(c, address(this), uint256(d));
        } else if (d < 0) {
            env.manager.sync(c);
            LabTok(Currency.unwrap(c)).transfer(address(env.manager), uint256(-d));
            env.manager.settle();
        }
    }
}
