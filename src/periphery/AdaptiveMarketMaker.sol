// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolId} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {BitMath} from "v4-core/libraries/BitMath.sol";
import {ICanary} from "../interfaces/ICanary.sol";
import {ICanaryStrategy} from "../interfaces/ICanaryStrategy.sol";
import {IRefOracle} from "../interfaces/IRefOracle.sol";
import {Liq} from "../lib/Liq.sol";
import {Sleeve} from "../lib/Types.sol";

// a market maker in five ranges. NOT claimed to make money, it shows what a sleeve can do with ticks.
//
//   three layers (core, middle, tail) around a centre that LEANS against inventory: holding too much token0 pulls
//   the quotes down, so token0 gets sold sooner and bought back later
//   two one sided orders with what the layers leave over: token0 just above, token1 just below. the side we want
//   to get rid of sits closer
//   width follows volatility. a sharp jump pulls everything out for a while
//   the middle layer reaches further to the side where other peoples liquidity is thinner (read tick by tick)
//   it hardly swaps: the orders rebalance it. only a badly lopsided sleeve trades, never worse than the feed allows
//
// every time setting is in seconds. prices it decides by come from the FEED; the pool is only used for where an order
// can sit without crossing, and a pool too far from the feed isnt quoted at all
contract AdaptiveMarketMaker is ICanaryStrategy {
    using StateLibrary for IPoolManager;

    uint32 public constant SAMPLE_EVERY = 1 minutes;
    int256 internal constant BPS = 10_000;
    uint256 public constant MAX_CROSSINGS = 24; // per side, when reading depth
    // widest depth read a config may ask for. empty stretches cost a read per bitmap word, which crossings dont count
    int24 public constant MAX_WINDOW = 10_000;
    uint256 internal constant VAR_SCALE = 1e6;

    enum Regime {
        Calm,
        Defensive,
        Out
    }

    struct Config {
        // volatility
        uint32 memorySecs; // roughly how far back the variance looks
        uint32 horizonSecs; // the move we size for: sigma over this long
        uint16 widthBps; // core half width = this x sigma, then held inside [minHalf, maxHalf]
        int24 minHalf;
        int24 maxHalf;
        int24 defendSigma; // sigma (ticks over the horizon) from which we go defensive
        // jumps
        int24 jumpTicks; // a move this big between two samples
        uint32 outSecs; // all out for this long after it
        uint32 defendSecs; // and defensive for this long after it (counted from the jump too)
        // inventory
        uint16 targetBps; // token0 share of value we lean towards
        uint16 skewBps; // how far the centre leans, as a share of the half width. at most 5000
        uint16 swapAtBps; // swap only when the lean is past this (10000 = all one token)
        int24 maxSlipTicks; // worst swap price, against the feed
        // discipline
        int24 guardTicks; // dont quote while the pool is further than this from the feed
        uint32 cooldown;
        // depth
        uint16 maxTiltBps; // the most the middle layer may be stretched. at most 5000
        int24 depthWindow; // ticks read on each side
    }

    struct State {
        int24 feedTick; // at the last sample
        uint40 sampledAt;
        uint40 jumpedAt;
        uint256 varRate; // ticks^2 per second, x VAR_SCALE
        // what the quotes standing now were built with
        uint40 quotedAt;
        Regime regime;
        int24 centre;
        int24 half;
        int24 tilt; // + = middle layer reaches further DOWN
        int32 lean; // inventory away from target, bps. + = too much token0
        uint256 size; // sleeve baseline when quoted. moves when money moves
    }

    ICanary public immutable hook;
    IPoolManager public immutable manager;
    IRefOracle public immutable oracle;
    PoolId public immutable pid;
    int24 public immutable spacing;

    mapping(uint32 => Config) internal cfg;
    mapping(uint32 => State) internal st;

    error NotHook();
    error NotCurator();
    error NotConfigured();
    error BadConfig();
    error NothingToDo();
    error PoolAway(int24 gap);

    event Configured(uint32 indexed id);
    event Quoted(uint32 indexed id, Regime regime, int24 centre, int24 half, int24 tilt, int32 lean, bool swapped);

    constructor(ICanary hook_, IPoolManager manager_, IRefOracle oracle_, PoolId pid_, int24 spacing_) {
        (hook, manager, oracle, pid, spacing) = (hook_, manager_, oracle_, pid_, spacing_);
    }

    // a starting point, in ticks (100 ticks ~ 1%)
    function defaults() public pure returns (Config memory) {
        return Config({
            memorySecs: 2 hours,
            horizonSecs: 1 hours,
            widthBps: 15_000,
            minHalf: 120,
            maxHalf: 600,
            defendSigma: 150,
            jumpTicks: 300,
            outSecs: 30 minutes,
            defendSecs: 3 hours,
            targetBps: 5000,
            skewBps: 5000,
            // whatever the stress cap keeps idle never trades through an order, so the lean levels off well short of
            // 10000 (about 6300 in the example, which is why 7000 never fired)
            swapAtBps: 6000,
            maxSlipTicks: 50,
            guardTicks: 40,
            cooldown: 10 minutes,
            maxTiltBps: 2500,
            depthWindow: 1200
        });
    }

    function configure(uint32 id, Config calldata c) external {
        if (msg.sender != hook.getSleeve(id).curator) revert NotCurator();
        if (
            c.memorySecs == 0 || c.horizonSecs == 0 || c.minHalf < spacing * 2 || c.maxHalf < c.minHalf
                || c.maxHalf > 5000 || c.jumpTicks <= 0 || c.targetBps == 0 || c.targetBps >= 10_000 || c.skewBps > 5000
                || c.maxTiltBps > 5000 || c.depthWindow < spacing || c.depthWindow > MAX_WINDOW || c.maxSlipTicks <= 0
                || c.guardTicks <= 0
        ) revert BadConfig();
        cfg[id] = c;
        st[id].quotedAt = 0; // new rules apply at once
        emit Configured(id);
    }

    function config(uint32 id) external view returns (Config memory) {
        return cfg[id];
    }

    function state(uint32 id) external view returns (State memory) {
        return st[id];
    }

    // ================================================================ volatility and jumps, from the feed only

    // keepers call this on a steady beat. a session that ends in a revert takes its own sample down with it
    function sample(uint32 id) public {
        Config storage c = cfg[id];
        if (c.horizonSecs == 0) revert NotConfigured();
        State storage s = st[id];
        if (s.sampledAt != 0 && block.timestamp < s.sampledAt + SAMPLE_EVERY) return;
        int24 t = _feedTick();
        if (s.sampledAt != 0) {
            uint256 dt = block.timestamp - s.sampledAt;
            uint256 d = _abs(t - s.feedTick);
            if (d >= uint24(c.jumpTicks)) s.jumpedAt = uint40(block.timestamp);
            // a fading average that weighs by TIME, so the beat can be anything
            s.varRate = (s.varRate * c.memorySecs + d * d * VAR_SCALE) / (c.memorySecs + dt);
        }
        s.feedTick = t;
        s.sampledAt = uint40(block.timestamp);
    }

    // typical move over the horizon, in ticks
    function sigma(uint32 id) public view returns (uint256) {
        return _sqrt((st[id].varRate * cfg[id].horizonSecs) / VAR_SCALE);
    }

    function regimeNow(uint32 id) public view returns (Regime) {
        Config storage c = cfg[id];
        uint256 at_ = st[id].jumpedAt;
        if (at_ != 0 && block.timestamp < at_ + c.outSecs) return Regime.Out;
        if (at_ != 0 && block.timestamp < at_ + c.defendSecs) return Regime.Defensive;
        return sigma(id) >= uint24(c.defendSigma) ? Regime.Defensive : Regime.Calm;
    }

    function halfNow(uint32 id) public view returns (int24) {
        Config storage c = cfg[id];
        uint256 h = (sigma(id) * c.widthBps) / 10_000;
        if (h < uint24(c.minHalf)) return _snap(c.minHalf);
        if (h > uint24(c.maxHalf)) return _snap(c.maxHalf);
        return _snap(int24(uint24(h)));
    }

    // ================================================================ the session

    // ANYONE may start one. the rules decide whether anything happens, the caller doesnt matter
    function onSession(uint32 id, address, bytes calldata) external {
        if (msg.sender != address(hook)) revert NotHook();
        Config storage c = cfg[id];
        if (c.horizonSecs == 0) revert NotConfigured();
        sample(id);
        State storage s = st[id];
        Sleeve memory me = hook.getSleeve(id);
        Regime r = regimeNow(id);

        if (r == Regime.Out) {
            if (me.ranges.length == 0) revert NothingToDo();
            _pull(me); // getting out never waits for a cooldown or a tidy pool
            s.regime = r;
            s.quotedAt = uint40(block.timestamp);
            emit Quoted(id, r, s.centre, s.half, 0, s.lean, false);
            return;
        }

        int24 feed = _feedTick();
        (, int24 spot) = _spot();
        if (_abs(spot - feed) > uint24(c.guardTicks)) revert PoolAway(spot - feed);
        int24 half = halfNow(id);
        if (me.ranges.length != 0 && !_due(c, s, me, r, feed, half)) revert NothingToDo();

        _pull(me);
        bool swapped = _swapIfLopsided(c, feed);
        _quote(c, s, r, feed, half);
        _fitUnderCap(id);

        s.regime = r;
        s.half = half;
        s.size = me.v0;
        s.quotedAt = uint40(block.timestamp);
        emit Quoted(id, r, s.centre, half, s.tilt, s.lean, swapped);
    }

    function _due(Config storage c, State storage s, Sleeve memory me, Regime r, int24 feed, int24 half)
        internal
        view
        returns (bool)
    {
        if (s.quotedAt == 0) return true;
        if (r > s.regime) return true; // getting more careful never waits
        if (block.timestamp < s.quotedAt + c.cooldown) return false;
        if (r != s.regime) return true;
        if (_abs(feed - s.centre) > uint24(s.half) / 2) return true; // price walked off
        if (half > (s.half * 3) / 2 || half < (s.half * 2) / 3) return true;
        return me.v0 > (s.size * 11) / 10 || me.v0 < (s.size * 9) / 10; // money moved in or out
    }

    function _pull(Sleeve memory me) internal {
        for (uint256 i; i < me.ranges.length; ++i) {
            hook.lp(me.ranges[i].lo, me.ranges[i].hi, -int256(uint256(me.ranges[i].L)));
        }
    }

    // ---------------------------------------------------------------- inventory

    // how far the token0 share is from target, -10000..10000
    function _lean(Config storage c) internal view returns (int256 lean, uint256 value0, uint256 total) {
        (int256 a0, int256 a1) = hook.inventory();
        (uint160 p,) = _spot();
        value0 = _in1(uint256(a0), p);
        total = value0 + uint256(a1);
        if (total == 0) return (0, 0, 0);
        int256 share = int256((value0 * 10_000) / total);
        int256 target = int256(uint256(c.targetBps));
        // scaled so that all in either token is exactly +-10000
        lean = share >= target ? ((share - target) * BPS) / (BPS - target) : ((share - target) * BPS) / target;
    }

    function _swapIfLopsided(Config storage c, int24 feed) internal returns (bool) {
        (int256 lean, uint256 value0, uint256 total) = _lean(c);
        if (total == 0 || _absInt(lean) <= c.swapAtBps) return false;
        uint256 want0 = (total * c.targetBps) / 10_000;
        (, int24 spot) = _spot();
        (int256 have0,) = hook.inventory();
        if (value0 > want0) {
            // sell half of whats over. the rest is left for the orders
            int24 floor_ = feed - c.maxSlipTicks;
            if (spot <= floor_) return false;
            uint256 amount = (uint256(have0) * (value0 - want0)) / (2 * value0);
            if (amount == 0) return false;
            hook.swap(true, -int256(amount), TickMath.getSqrtPriceAtTick(floor_));
        } else {
            int24 ceil_ = feed + c.maxSlipTicks;
            if (spot >= ceil_) return false;
            uint256 amount = (want0 - value0) / 2;
            if (amount == 0) return false;
            hook.swap(false, -int256(amount), TickMath.getSqrtPriceAtTick(ceil_));
        }
        return true;
    }

    // ---------------------------------------------------------------- the five ranges

    function _quote(Config storage c, State storage s, Regime r, int24 feed, int24 half) internal {
        (int256 lean,,) = _lean(c);
        // too much token0: the centre drops below the feed. not snapped here: the whole lean can be under one spacing,
        // so only the edges of the ranges are, and to the NEAREST usable tick
        int24 centre = feed - int24((int256(half) * int256(uint256(c.skewBps)) * lean) / (BPS * BPS));
        int24 tilt = _tilt(c);
        s.centre = centre;
        s.lean = int32(lean);
        s.tilt = tilt;

        bool calm = r == Regime.Calm;
        (int256 b0, int256 b1) = hook.inventory(); // every layer is sized off the same starting amounts
        // middle: 3 half widths each way, stretched toward the thinner side
        int24 stretch = int24((int256(half) * 3 * tilt) / BPS);
        _layer(b0, b1, centre - half * 3 - stretch, centre + half * 3 - stretch, 2500);
        // tail: 9 each way. defensive puts more far out and drops the core
        _layer(b0, b1, centre - half * 9, centre + half * 9, calm ? 1500 : 3500);
        if (calm) _layer(b0, b1, centre - half, centre + half, 3500);

        _orders(r, lean, feed, half);
    }

    // `bps` of each starting amount. the scarcer side decides how much goes in
    function _layer(int256 b0, int256 b1, int24 lo, int24 hi, uint256 bps) internal {
        lo = _snap(lo + spacing / 2);
        hi = _snap(hi + spacing / 2);
        if (hi <= lo) hi = lo + spacing;
        _add(lo, hi, (uint256(b0) * bps) / 10_000, (uint256(b1) * bps) / 10_000);
    }

    // everything left of token0 goes just above the market, everything left of token1 just below
    function _orders(Regime r, int256 lean, int24 feed, int24 half) internal {
        (, int24 spot) = _spot();
        int256 gap = int256(r == Regime.Calm ? half / 2 : half * 2);
        // the side we want less of moves in, the other moves out
        int24 askGap = int24((gap * (BPS - lean)) / BPS);
        int24 bidGap = int24((gap * (BPS + lean)) / BPS);
        int24 width = _snap(half);

        // never sell below the feed, never buy above it, whatever the pool says right now
        int24 above = spot > feed ? spot : feed;
        int24 below = spot < feed ? spot : feed;
        int24 askLo = _snap(above) + spacing + _snap(askGap);
        int24 bidHi = _snap(below) - _snap(bidGap);

        (int256 have0, int256 have1) = hook.inventory();
        _add(askLo, askLo + width, uint256(have0), 0);
        _add(bidHi - width, bidHi, 0, uint256(have1));
    }

    // ---------------------------------------------------------------- depth, tick by tick

    // average liquidity within `window` ticks below and above the price, walking the tick bitmap and adding up
    // liquidityNet at every initialised tick. call it with our own ranges out and its everybody elses.
    // (anyone can add liquidity for one block to move this, so all it may do is stretch one layer a bounded amount)
    function depth(int24 window) public view returns (uint256 below, uint256 above) {
        (, int24 spot) = _spot();
        uint128 active = manager.getLiquidity(pid);
        below = _walk(spot, active, window, false);
        above = _walk(spot, active, window, true);
    }

    function _walk(int24 from, uint128 active, int24 window, bool up) internal view returns (uint256 mean) {
        int24 end = up ? from + window : from - window;
        int24 at_ = from; // how far we have measured
        int24 search = from; // where to look for the next initialised tick
        int256 L = int256(uint256(active));
        uint256 sum;
        for (uint256 n; n < MAX_CROSSINGS; ++n) {
            (int24 next, bool found) = _nextTick(search, end, up);
            int24 stop = found ? next : end;
            sum += uint256(L > 0 ? L : int256(0)) * _abs(stop - at_);
            at_ = stop;
            if (!found) break;
            (, int128 net) = manager.getTickLiquidity(pid, next);
            // going up past a tick adds its net, going down past it takes it away
            L += up ? int256(net) : -int256(net);
            search = up ? next : next - 1; // looking down includes the tick we ask from, so step off it
        }
        uint256 covered = _abs(at_ - from); // short of the window if there were too many ticks to cross
        return covered == 0 ? active : sum / covered;
    }

    // the next initialised tick going up (> t) or down (<= t), not past `end`
    function _nextTick(int24 t, int24 end, bool up) internal view returns (int24 next, bool found) {
        int24 c = t / spacing;
        if (t < 0 && t % spacing != 0) c -= 1;
        if (up) c += 1;
        int24 last = end / spacing;
        while (up ? c <= last : c >= last) {
            int16 word = int16(c >> 8);
            uint8 bit = uint8(uint24(c) & 0xff);
            uint256 map = manager.getTickBitmap(pid, word);
            map &= up ? ~((uint256(1) << bit) - 1) : type(uint256).max >> (255 - bit);
            if (map != 0) {
                uint8 hit = up ? BitMath.leastSignificantBit(map) : BitMath.mostSignificantBit(map);
                next = ((int24(word) << 8) + int24(uint24(hit))) * spacing;
                return (next, up ? next <= end : next >= end);
            }
            c = up ? (int24(word) + 1) << 8 : (int24(word) << 8) - 1;
        }
        return (0, false);
    }

    // + stretches the middle layer DOWN (below is thinner than above)
    function _tilt(Config storage c) internal view returns (int24) {
        if (c.maxTiltBps == 0) return 0;
        (uint256 below, uint256 above) = depth(c.depthWindow);
        if (below + above == 0) return 0;
        int256 diff = ((int256(above) - int256(below)) * BPS) / int256(above + below);
        return int24((diff * int256(uint256(c.maxTiltBps))) / BPS);
    }

    // ---------------------------------------------------------------- small things

    // narrow shapes are allowed less. shrink everything evenly if we went over, keep the rest idle
    function _fitUnderCap(uint32 id) internal {
        (uint256 v, uint256 cap) = hook.positionLimit();
        if (v <= cap) return;
        uint256 over = v - (cap * 998) / 1000;
        Sleeve memory me = hook.getSleeve(id);
        for (uint256 i; i < me.ranges.length; ++i) {
            uint256 cut = (uint256(me.ranges[i].L) * over) / v + 1;
            if (cut > me.ranges[i].L) cut = me.ranges[i].L;
            hook.lp(me.ranges[i].lo, me.ranges[i].hi, -int256(cut));
        }
    }

    function _add(int24 lo, int24 hi, uint256 b0, uint256 b1) internal {
        (uint160 spot,) = _spot();
        uint256 L = Liq.forAmounts(spot, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), b0, b1);
        L = (L * 999) / 1000; // room for the manager rounding against us
        if (L != 0) hook.lp(lo, hi, int256(L));
    }

    function _spot() internal view returns (uint160 p, int24 t) {
        (p, t,,) = manager.getSlot0(pid);
    }

    function _feedTick() internal view returns (int24) {
        (uint160 p,) = oracle.latest();
        return TickMath.getTickAtSqrtPrice(p);
    }

    function _in1(uint256 a0, uint160 p) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, p, 1 << 96), p, 1 << 96);
    }

    // down to a usable tick, also for negative ones
    function _snap(int24 t) internal view returns (int24) {
        int24 q = t / spacing;
        if (t < 0 && t % spacing != 0) q -= 1;
        return q * spacing;
    }

    function _abs(int24 x) internal pure returns (uint256) {
        return uint24(x < 0 ? -x : x);
    }

    function _absInt(int256 x) internal pure returns (uint256) {
        return uint256(x < 0 ? -x : x);
    }

    function _sqrt(uint256 x) internal pure returns (uint256 y) {
        y = x;
        uint256 z = x / 2 + 1;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
    }
}
