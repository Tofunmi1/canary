// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolId} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {ICanary} from "../interfaces/ICanary.sol";
import {ICanaryStrategy} from "../interfaces/ICanaryStrategy.sol";
import {IRefOracle} from "../interfaces/IRefOracle.sol";
import {Liq} from "../lib/Liq.sol";
import {Sleeve, MAX_RANGES} from "../lib/Types.sol";

// one strategy contract for the usual liquidity strategies. they only differ in four choices:
//   where to centre      the feed, a lagging average of it, or a fixed tick
//   what shape           up to 5 legs around the centre, width fixed or following volatility
//   when to move         the centre drifted, volatility changed, a timer, or step aside when it gets wild
//   how to rebalance     swap to a target mix, or dont swap and park the leftover as a one sided order
//
// stateless about money, one deployment serves every sleeve. the curator only sets numbers. ANYONE may trigger a
// session, the caller is ignored: the rules decide whether anything happens
contract GenericStrategy is ICanaryStrategy {
    using StateLibrary for IPoolManager;

    uint8 public constant CENTRE_FEED = 0;
    uint8 public constant CENTRE_AVERAGE = 1;
    uint8 public constant CENTRE_FIXED = 2;
    uint256 public constant MAX_LEGS = MAX_RANGES - 1; // one slot is kept for the leftover order
    uint32 public constant SAMPLE_EVERY = 5 minutes;

    // from/to are percent of the half width, measured from the centre. (-100, 100) is one range around it,
    // (0, 100) sits entirely above. weight is the share (bps) of EACH token this leg may use
    struct Leg {
        int16 from;
        int16 to;
        uint16 weight;
    }

    struct Config {
        uint8 centre;
        int24 fixedTick; // CENTRE_FIXED only
        int24 half; // half width in ticks when volMult is 0
        uint16 volMult; // else half width = volMult * typical move, held inside [minHalf, maxHalf]
        int24 minHalf;
        int24 maxHalf;
        uint16 driftPct; // move when the centre is this % of the half width away. 0 = never
        uint32 interval; // also move this often. 0 = no timer
        uint32 cooldown;
        uint16 targetBps; // swap so token0 is this share of the value before placing. 0 = never swap
        int24 limitWidth; // place whats left over as a one sided order this wide next to the price. 0 = leave idle
        uint32 parkAbove; // pull everything while the typical move (ticks x16) is above this. 0 = never
        Leg[] legs;
    }

    struct State {
        int24 feedTick; // at the last sample
        int24 average; // slow average of the feed tick
        uint32 move; // smoothed |change| per sample, ticks x16
        uint40 sampledAt;
        uint40 movedAt;
        int24 centre; // what the current placement was built around
        int24 half;
    }

    ICanary public immutable hook;
    IPoolManager public immutable manager;
    IRefOracle public immutable oracle;
    PoolId public immutable pid;
    int24 public immutable spacing;

    mapping(uint32 => Config) internal cfg;
    mapping(uint32 => State) public state;
    uint32 transient _openId;

    error NotHook();
    error NotCurator();
    error NotConfigured();
    error BadConfig();
    error NothingToDo();

    event Configured(uint32 indexed id);
    event Placed(uint32 indexed id, int24 centre, int24 half, bool parked);

    constructor(ICanary hook_, IPoolManager manager_, IRefOracle oracle_, PoolId pid_, int24 spacing_) {
        hook = hook_;
        manager = manager_;
        oracle = oracle_;
        pid = pid_;
        spacing = spacing_;
    }

    function configure(uint32 id, Config calldata c) external {
        if (msg.sender != hook.getSleeve(id).curator) revert NotCurator();
        if (c.centre > CENTRE_FIXED || c.legs.length > MAX_LEGS || c.targetBps > 10_000) revert BadConfig();
        if (c.legs.length == 0 && c.limitWidth == 0) revert BadConfig(); // would never place anything
        if (c.volMult == 0 ? c.half < spacing : (c.minHalf < spacing || c.maxHalf < c.minHalf)) revert BadConfig();
        if (c.limitWidth != 0 && c.limitWidth < spacing) revert BadConfig();
        uint256 total;
        for (uint256 i; i < c.legs.length; ++i) {
            if (c.legs[i].from >= c.legs[i].to || c.legs[i].weight == 0) revert BadConfig();
            total += c.legs[i].weight;
        }
        if (total > 10_000) revert BadConfig();
        cfg[id] = c;
        state[id].movedAt = 0; // new rules apply at once
        state[id].half = 0;
        emit Configured(id);
    }

    function config(uint32 id) external view returns (Config memory) {
        return cfg[id];
    }

    // volatility and the slow average, from the FEED only. the pool can be pushed around for a block, anyone could.
    // keepers: call this on its own on a regular beat. a session that ends in NothingToDo reverts and takes the
    // sample it made down with it
    function sample(uint32 id) public {
        State storage s = state[id];
        if (s.sampledAt != 0 && block.timestamp < s.sampledAt + SAMPLE_EVERY) return;
        int24 t = _feedTick();
        if (s.sampledAt == 0) {
            s.average = t;
        } else {
            int24 d = t > s.feedTick ? t - s.feedTick : s.feedTick - t;
            s.move = uint32((uint256(s.move) * 7 + uint256(uint24(d)) * 16) / 8);
            s.average = int24((int256(s.average) * 15 + t) / 16);
        }
        s.feedTick = t;
        s.sampledAt = uint40(block.timestamp);
    }

    function onSession(uint32 id, address, bytes calldata) external {
        if (msg.sender != address(hook)) revert NotHook();
        Config storage c = cfg[id];
        if (c.legs.length == 0 && c.limitWidth == 0) revert NotConfigured();
        _openId = id;
        sample(id);
        State storage s = state[id];
        Sleeve memory me = hook.getSleeve(id);
        bool parked = c.parkAbove != 0 && s.move > c.parkAbove;
        int24 centre = _centre(c, s);
        int24 half = _half(c, s);

        if (parked) {
            if (me.ranges.length == 0) revert NothingToDo(); // stepping aside ignores the cooldown on purpose
        } else if (me.ranges.length != 0) {
            if (block.timestamp < s.movedAt + c.cooldown || !_due(c, s, centre, half)) revert NothingToDo();
        }

        for (uint256 i; i < me.ranges.length; ++i) {
            hook.lp(me.ranges[i].lo, me.ranges[i].hi, -int256(uint256(me.ranges[i].L)));
        }
        if (!parked) {
            if (c.targetBps != 0) _swapTo(c.targetBps);
            _placeLegs(c, centre, half);
            if (c.limitWidth != 0) _placeLeftover(c.limitWidth);
            _fitUnderCap();
        }
        s.movedAt = uint40(block.timestamp);
        s.centre = centre;
        s.half = half;
        emit Placed(id, centre, half, parked);
    }

    // ---------------------------------------------------------------- the four choices

    function _centre(Config storage c, State storage s) internal view returns (int24) {
        if (c.centre == CENTRE_FIXED) return c.fixedTick;
        return c.centre == CENTRE_AVERAGE ? s.average : s.feedTick;
    }

    function _half(Config storage c, State storage s) internal view returns (int24 h) {
        if (c.volMult == 0) return c.half;
        uint256 v = (uint256(s.move) * c.volMult) / 16;
        if (v < uint24(c.minHalf)) return c.minHalf;
        if (v > uint24(c.maxHalf)) return c.maxHalf;
        return int24(uint24(v));
    }

    function _due(Config storage c, State storage s, int24 centre, int24 half) internal view returns (bool) {
        if (s.half == 0) return true; // rules just changed
        if (c.interval != 0 && block.timestamp >= s.movedAt + c.interval) return true;
        if (c.volMult != 0 && (half > (s.half * 3) / 2 || half < (s.half * 2) / 3)) return true;
        if (c.driftPct == 0) return false;
        int24 off = centre > s.centre ? centre - s.centre : s.centre - centre;
        return int256(off) * 100 > int256(s.half) * int256(uint256(c.driftPct));
    }

    // trade toward the target mix. the price limit is set off the feed, so a pushed pool just stops the trade
    function _swapTo(uint16 targetBps) internal {
        (int256 a0, int256 a1) = hook.inventory();
        (uint160 spot, int24 tick) = _spot();
        uint256 v0 = _in1(uint256(a0), spot);
        uint256 total = v0 + uint256(a1);
        uint256 want0 = (total * targetBps) / 10_000;
        int24 ref = _feedTick();
        if (v0 > want0 + total / 200) {
            uint160 limit = TickMath.getSqrtPriceAtTick(ref - 60);
            if (spot > limit && tick > ref - 60) {
                hook.swap(true, -int256((uint256(a0) * (v0 - want0)) / v0), limit);
            }
        } else if (want0 > v0 + total / 200) {
            uint160 limit = TickMath.getSqrtPriceAtTick(ref + 60);
            if (spot < limit && tick < ref + 60) hook.swap(false, -int256(want0 - v0), limit);
        }
    }

    function _placeLegs(Config storage c, int24 centre, int24 half) internal {
        (int256 a0, int256 a1) = hook.inventory(); // every leg is sized off the same starting amounts
        (uint160 spot,) = _spot();
        uint256 n = c.legs.length;
        for (uint256 i; i < n; ++i) {
            Leg memory g = c.legs[i];
            // round to the NEAREST usable tick, except that a leg meant to sit fully on one side stays on that side
            int24 base = _snap(centre + spacing / 2);
            int24 lo = base + int24((int256(half) * g.from) / 100);
            int24 hi = base + int24((int256(half) * g.to) / 100);
            lo = g.from > 0 ? _snap(lo + spacing - 1) : _snap(lo + spacing / 2);
            hi = g.to < 0 ? _snap(hi) : _snap(hi + spacing / 2);
            if (hi <= lo) hi = lo + spacing;
            _add(spot, lo, hi, (uint256(a0) * g.weight) / 10_000, (uint256(a1) * g.weight) / 10_000);
        }
    }

    // whatever is left is mostly one token. put it just on the far side of the price: the market buys it off us as it
    // moves, and pays a fee for doing it. no swap of our own
    function _placeLeftover(int24 width) internal {
        (int256 a0, int256 a1) = hook.inventory();
        (uint160 spot, int24 tick) = _spot();
        int24 floor_ = _snap(tick);
        if (_in1(uint256(a0), spot) > uint256(a1)) {
            int24 lo = floor_ + spacing; // above the price: only token0 goes in
            _add(spot, lo, lo + _snap(width), uint256(a0), 0);
        } else {
            _add(spot, floor_ - _snap(width), floor_, 0, uint256(a1)); // below: only token1
        }
    }

    // narrow or one sided shapes are allowed less. shrink everything evenly if we went over, keep the rest idle
    function _fitUnderCap() internal {
        (uint256 v, uint256 cap) = hook.positionLimit();
        if (v <= cap) return;
        uint256 over = v - (cap * 998) / 1000; // aim a hair under, the hook's number is the law
        Sleeve memory me = hook.getSleeve(_openId);
        for (uint256 i; i < me.ranges.length; ++i) {
            uint256 cut = (uint256(me.ranges[i].L) * over) / v + 1;
            if (cut > me.ranges[i].L) cut = me.ranges[i].L;
            hook.lp(me.ranges[i].lo, me.ranges[i].hi, -int256(cut));
        }
    }

    function _add(uint160 spot, int24 lo, int24 hi, uint256 b0, uint256 b1) internal {
        uint256 L = Liq.forAmounts(spot, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), b0, b1);
        L = (L * 999) / 1000; // room for the manager rounding against us
        if (L != 0) hook.lp(lo, hi, int256(L));
    }

    // ---------------------------------------------------------------- reads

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
}
