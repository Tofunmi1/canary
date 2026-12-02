// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolId} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {ICanary} from "../interfaces/ICanary.sol";
import {ICanaryStrategy} from "../interfaces/ICanaryStrategy.sol";
import {IRefOracle} from "../interfaces/IRefOracle.sol";
import {Liq} from "../lib/Liq.sol";
import {Score} from "../lib/Score.sol";
import {Sleeve} from "../lib/Types.sol";

// one static band, held. this is the only shape in the replay that cleared every gate on a pegged pair, and it
// cleared them by doing nothing: a +-5..10 bp range on usdc/usdt earned 1.5-2.2% a year over full range with zero
// moves, and a stop at 50 bp would never have fired (see docs/STABLE_BAND.md).
//
//   open once at the feed tick, then never re-centre and never resize. the band is the position.
//   the pool may wander inside the band; a session does nothing.
//   if the pool is pushed away from the feed, pull and wait. the band is not re-quoted at the pushed price.
//   if the FEED itself walks past `stopTicks` from the centre, stop for good. on a pegged pair that is a depeg,
//   and the right answer is to be out, not to chase it down.
//   the curator re-opens by calling configure() or reset(); neither happens on its own.
//
// sizing happens once, at the open, and stops at `maxUtilBps` of positionLimit().cap. money over the cap stays idle:
// this strategy is capacity limited by construction and says so.
//
// the same contract runs a wide band on a volatile pair: see wideDefaults() and docs/WIDE_BAND.md. it is the same
// mechanism (range choice, held), not a second one.
contract StableBand is ICanaryStrategy {
    using StateLibrary for IPoolManager;

    struct Config {
        int24 halfTicks; // half width of the band
        int24 guardTicks; // pool further than this from the feed: pull, dont quote
        int24 stopTicks; // feed further than this from the centre: stop for good
        int24 reenterTicks; // feed must be this close to the centre to come back
        uint32 reenterAfter; // seconds out before coming back
        uint16 maxUtilBps; // most of positionLimit().cap the band may be worth
    }

    struct State {
        int24 centre; // set at the open, never moves by itself
        int24 half;
        uint40 openedAt;
        uint40 outAt; // when it last pulled
        bool out; // pulled, waiting
        bool stopped; // latched until reset
        bool pending; // configure/reset asked for a fresh open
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
    error AlreadyStopped();

    event Configured(uint32 indexed id);
    event Opened(uint32 indexed id, int24 centre, int24 half, uint128 L);
    event Pulled(uint32 indexed id, int24 gap);
    event Stopped(uint32 indexed id, int24 feed);
    event Reset(uint32 indexed id);

    constructor(ICanary hook_, IPoolManager manager_, IRefOracle oracle_, PoolId pid_, int24 spacing_) {
        (hook, manager, oracle, pid, spacing) = (hook_, manager_, oracle_, pid_, spacing_);
    }

    // a starting point, in ticks. at a 1 bp tick spacing this is +-10 bp, a 0.3% guard, a 0.5% stop
    function defaults() public view returns (Config memory) {
        int24 unit = spacing;
        return Config({
            halfTicks: unit * 10,
            // 30 ticks is 0.3% at a 1 bp spacing, matching the comment above and the replayed guard (50 bp). it
            // was 3 (0.03%), which the replay's own reference trips 75% of the time: the band would have sat out
            // three quarters of the window and would not have been the strategy that was measured.
            guardTicks: unit * 30,
            stopTicks: unit * 50,
            reenterTicks: unit * 10,
            reenterAfter: 30 minutes,
            maxUtilBps: 9_950
        });
    }

    // a wide band for a volatile pair: hold about +-20% through trends and never re-centre. this is the same
    // mechanism as the stable band, not a new one (see docs/WIDE_BAND.md).
    // the stop is a regime latch (about +-30%), not a depeg stop: a trend is not a reason to leave a wide band,
    // and the replay never left it. the guard sits below the hook's session deviation limit, so a pushed pool is
    // pulled rather than quoted at a price nobody else is at.
    function wideDefaults() public pure returns (Config memory) {
        return Config({
            halfTicks: 2_000, // about +-20% (the replay's [0.8, 1.2] is asymmetric in ticks; this is close)
            guardTicks: 90, // below the 1% session limit in the shipped config
            stopTicks: 3_000, // a regime break, not noise
            reenterTicks: 2_000,
            reenterAfter: 1 hours,
            maxUtilBps: 9_950
        });
    }

    function configure(uint32 id, Config calldata c) external {
        if (msg.sender != hook.getSleeve(id).curator) revert NotCurator();
        // only the band itself has to sit on usable ticks. the guard, the stop and the re-entry distance are just
        // distances from the feed, so they may be finer than the spacing
        int24 half = _snap(c.halfTicks);
        if (
            half < spacing || c.guardTicks <= 0 || c.stopTicks <= half || c.reenterTicks <= 0
                || c.reenterTicks > c.stopTicks || c.maxUtilBps == 0 || c.maxUtilBps > 10_000
        ) revert BadConfig();
        cfg[id] = Config(half, c.guardTicks, c.stopTicks, c.reenterTicks, c.reenterAfter, c.maxUtilBps);
        // new rules only ever take effect through a fresh open, at the price of the day
        _restart(id);
        emit Configured(id);
    }

    // out of a stop, or back in after a change of mind. the next session opens at the feed, not at the old centre
    function reset(uint32 id) external {
        if (msg.sender != hook.getSleeve(id).curator) revert NotCurator();
        if (cfg[id].halfTicks == 0) revert NotConfigured();
        _restart(id);
        emit Reset(id);
    }

    function config(uint32 id) external view returns (Config memory) {
        return cfg[id];
    }

    function state(uint32 id) external view returns (State memory) {
        return st[id];
    }

    // the band that is standing, or would stand at the next open
    function band(uint32 id) external view returns (int24 lo, int24 hi) {
        State storage s = st[id];
        int24 centre = s.openedAt == 0 || s.pending ? _snap(_feedTick()) : s.centre;
        int24 half = s.openedAt == 0 || s.pending ? _snap(cfg[id].halfTicks) : s.half;
        return (centre - half, centre + half);
    }

    // ================================================================ the session

    // ANYONE may start one. the rules decide whether anything happens, the caller doesnt matter
    function onSession(uint32 id, address, bytes calldata) external {
        if (msg.sender != address(hook)) revert NotHook();
        Config storage c = cfg[id];
        if (c.halfTicks == 0) revert NotConfigured();
        State storage s = st[id];
        if (s.stopped) revert AlreadyStopped();

        Sleeve memory me = hook.getSleeve(id);
        int24 feed = _feedTick();

        // a fresh open: first time, or after configure/reset. always at the feed of the moment
        if (s.openedAt == 0 || s.pending) {
            (, int24 spot) = _spot();
            if (_abs(spot - feed) > uint24(c.guardTicks)) revert PoolAway(spot - feed);
            if (me.ranges.length != 0) _pull(me); // configure() while a band was standing
            s.centre = _snap(feed);
            s.half = _snap(c.halfTicks);
            s.openedAt = uint40(block.timestamp);
            s.outAt = 0;
            s.out = false;
            s.stopped = false;
            s.pending = false;
            uint128 L = _open(s, c);
            emit Opened(id, s.centre, s.half, L);
            return;
        }

        // the feed itself left the band's neighbourhood. that is a depeg on a pegged pair: out, and stay out
        if (_abs(feed - s.centre) > uint24(c.stopTicks)) {
            if (me.ranges.length != 0) _pull(me);
            s.out = true;
            s.outAt = uint40(block.timestamp);
            s.stopped = true;
            emit Stopped(id, feed);
            return;
        }

        (, int24 pool) = _spot();
        if (me.ranges.length != 0) {
            if (s.out) {
                // the band is back without us having opened it. treat it as standing and carry on
                s.out = false;
                s.outAt = 0;
            }
            if (_abs(pool - feed) > uint24(c.guardTicks)) {
                _pull(me);
                s.out = true;
                s.outAt = uint40(block.timestamp);
                emit Pulled(id, pool - feed);
                return;
            }
            revert NothingToDo(); // in the pool, in the band: there is nothing to do, ever
        }

        // out of the pool. come back only after the wait, only if the feed is back near the centre, and only if
        // the pool is honest about where it is
        if (!s.out) {
            s.out = true;
            s.outAt = uint40(block.timestamp);
        }
        if (block.timestamp < uint256(s.outAt) + c.reenterAfter) revert NothingToDo();
        if (_abs(feed - s.centre) > uint24(c.reenterTicks)) revert NothingToDo();
        if (_abs(pool - feed) > uint24(c.guardTicks)) revert PoolAway(pool - feed);
        uint128 back = _open(s, c);
        s.out = false;
        s.outAt = 0;
        emit Opened(id, s.centre, s.half, back);
    }

    // ================================================================ the band

    // one range, sized from what the sleeve holds, cut down to the cap. never re-centres, never trades
    function _open(State storage s, Config storage c) internal returns (uint128 L) {
        int24 lo = s.centre - s.half;
        int24 hi = s.centre + s.half;
        (uint160 spot,) = _spot();
        (int256 a0, int256 a1) = hook.inventory();
        uint256 b0 = a0 > 0 ? uint256(a0) : 0;
        uint256 b1 = a1 > 0 ? uint256(a1) : 0;
        L = Liq.forAmounts(spot, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), b0, b1);
        L = uint128((uint256(L) * 999) / 1000); // room for the manager rounding against us
        if (L == 0) revert NothingToDo();

        // stop at the cap BEFORE placing, so a tight cap leaves money idle instead of being unwound later
        (, uint256 cap) = hook.positionLimit();
        uint256 room = (cap * c.maxUtilBps) / 10_000;
        (uint256 v,) = Score.valueAtR(L, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), spot);
        if (v > room) {
            L = uint128((uint256(L) * room) / v);
            if (L == 0) revert NothingToDo();
        }
        hook.lp(lo, hi, int256(uint256(L)));

        // the cap depends on the SHAPE of what stands, so ask again now that it stands. this only ever trims
        (uint256 standing, uint256 cap2) = hook.positionLimit();
        uint256 room2 = (cap2 * c.maxUtilBps) / 10_000;
        if (standing > room2) {
            uint256 cut = (uint256(L) * (standing - room2)) / standing + 1;
            if (cut >= L) revert NothingToDo(); // the shape leaves no room at all; take the whole open back
            hook.lp(lo, hi, -int256(cut));
            L -= uint128(cut);
        }
    }

    function _pull(Sleeve memory me) internal {
        for (uint256 i; i < me.ranges.length; ++i) {
            hook.lp(me.ranges[i].lo, me.ranges[i].hi, -int256(uint256(me.ranges[i].L)));
        }
    }

    function _restart(uint32 id) internal {
        State storage s = st[id];
        s.pending = true;
        s.stopped = false;
        s.out = false;
        s.outAt = 0;
    }

    // ================================================================ small things

    function _spot() internal view returns (uint160 p, int24 t) {
        (p, t,,) = manager.getSlot0(pid);
    }

    function _feedTick() internal view returns (int24) {
        (uint160 p,) = oracle.latest();
        return TickMath.getTickAtSqrtPrice(p);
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
}
