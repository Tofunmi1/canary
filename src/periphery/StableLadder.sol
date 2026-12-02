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

// StableBand with three layers instead of one: a tight core, a middle band and a wide backstop, all around the same
// centre, all held. on real usdc/usdt swaps (1 bp pool, 179 days) the 50/30/20 split of +-3, +-10 and +-50 bp earned
// 0.74 points a year over full range, against 0.52 for the best single band, and was ahead in both halves. a
// ladder that never moves is the only kind of thing that kept winning there. see research/stable-v2.
//
//   opens all layers once at the feed tick, never re-centres, never resizes, never swaps.
//   pool pushed away from the feed: pull everything, wait, come back on the SAME layers.
//   feed walks past stopTicks from the centre: stop for good, only the curator restarts it.
//
// not proven to earn. one pool, picked from 14 versions, so the edge is probably overstated until a second pool says
// the same. the crash is the same as a single band's: a gap past the outer layer costs the position, not the yield.
contract StableLadder is ICanaryStrategy {
    using StateLibrary for IPoolManager;

    uint256 internal constant LAYERS = 3;

    struct Config {
        int24[3] halfTicks; // narrow to wide
        uint16[3] weightBps; // share of the money in each, adds up to 10,000
        int24 guardTicks; // pool further than this from the feed: pull, dont quote
        int24 stopTicks; // feed further than this from the centre: stop for good
        int24 reenterTicks; // feed must be this close to the centre to come back
        uint32 reenterAfter; // seconds out before coming back
        uint16 maxUtilBps; // most of positionLimit().cap the ladder may be worth
    }

    struct State {
        int24 centre; // set at the open, never moves by itself
        uint40 openedAt;
        uint40 outAt;
        bool out;
        bool stopped;
        bool pending;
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
    event Opened(uint32 indexed id, int24 centre, uint128 narrow, uint128 middle, uint128 wide);
    event Pulled(uint32 indexed id, int24 gap);
    event Stopped(uint32 indexed id, int24 feed);
    event Reset(uint32 indexed id);

    constructor(ICanary hook_, IPoolManager manager_, IRefOracle oracle_, PoolId pid_, int24 spacing_) {
        (hook, manager, oracle, pid, spacing) = (hook_, manager_, oracle_, pid_, spacing_);
    }

    // the ladder from the replay, in ticks. at a 1 bp spacing: +-3, +-10, +-50 bp, 50% / 30% / 20%
    function defaults() public view returns (Config memory) {
        int24 u = spacing;
        return Config({
            halfTicks: [u * 3, u * 10, u * 50],
            weightBps: [uint16(5_000), 3_000, 2_000],
            // 0.3% at a 1 bp spacing, for the same reason as StableBand: 3 ticks (0.03%) trips on ordinary
            // pegged-pair noise and the replay does not model it. see docs/STABLE_LADDER.md.
            guardTicks: u * 30,
            stopTicks: u * 100,
            reenterTicks: u * 10,
            reenterAfter: 30 minutes,
            maxUtilBps: 9_950
        });
    }

    function configure(uint32 id, Config calldata c) external {
        if (msg.sender != hook.getSleeve(id).curator) revert NotCurator();
        Config memory k = c;
        uint256 total;
        int24 last;
        for (uint256 i; i < LAYERS; ++i) {
            k.halfTicks[i] = _snap(c.halfTicks[i]);
            if (k.halfTicks[i] < spacing || k.halfTicks[i] <= last || c.weightBps[i] == 0) revert BadConfig();
            last = k.halfTicks[i];
            total += c.weightBps[i];
        }
        if (
            total != 10_000 || c.guardTicks <= 0 || c.stopTicks <= last || c.reenterTicks <= 0
                || c.reenterTicks > c.stopTicks || c.maxUtilBps == 0 || c.maxUtilBps > 10_000
        ) revert BadConfig();
        cfg[id] = k;
        _restart(id); // new rules only take effect through a fresh open, at the price of the day
        emit Configured(id);
    }

    function reset(uint32 id) external {
        if (msg.sender != hook.getSleeve(id).curator) revert NotCurator();
        if (cfg[id].weightBps[0] == 0) revert NotConfigured();
        _restart(id);
        emit Reset(id);
    }

    function config(uint32 id) external view returns (Config memory) {
        return cfg[id];
    }

    function state(uint32 id) external view returns (State memory) {
        return st[id];
    }

    // ================================================================ the session

    // ANYONE may start one. the rules decide whether anything happens, the caller doesnt matter
    function onSession(uint32 id, address, bytes calldata) external {
        if (msg.sender != address(hook)) revert NotHook();
        Config storage c = cfg[id];
        if (c.weightBps[0] == 0) revert NotConfigured();
        State storage s = st[id];
        if (s.stopped) revert AlreadyStopped();

        Sleeve memory me = hook.getSleeve(id);
        int24 feed = _feedTick();

        if (s.openedAt == 0 || s.pending) {
            (, int24 spot) = _spot();
            if (_abs(spot - feed) > uint24(c.guardTicks)) revert PoolAway(spot - feed);
            if (me.ranges.length != 0) _pull(me);
            s.centre = _snap(feed);
            s.openedAt = uint40(block.timestamp);
            s.outAt = 0;
            s.out = false;
            s.stopped = false;
            s.pending = false;
            _open(id, s, c);
            return;
        }

        // the feed itself left: a depeg. out, and stay out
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
            revert NothingToDo();
        }

        if (!s.out) {
            s.out = true;
            s.outAt = uint40(block.timestamp);
        }
        if (block.timestamp < uint256(s.outAt) + c.reenterAfter) revert NothingToDo();
        if (_abs(feed - s.centre) > uint24(c.reenterTicks)) revert NothingToDo();
        if (_abs(pool - feed) > uint24(c.guardTicks)) revert PoolAway(pool - feed);
        _open(id, s, c);
        s.out = false;
        s.outAt = 0;
    }

    // ================================================================ the ladder

    // each layer gets its share of what the sleeve holds, all cut by the same factor if the cap is short. never trades
    function _open(uint32 id, State storage s, Config storage c) internal {
        (uint160 spot,) = _spot();
        (int256 a0, int256 a1) = hook.inventory();
        uint256 b0 = a0 > 0 ? uint256(a0) : 0;
        uint256 b1 = a1 > 0 ? uint256(a1) : 0;

        int24[3] memory lo;
        int24[3] memory hi;
        uint128[3] memory L;
        uint256 value;
        for (uint256 i; i < LAYERS; ++i) {
            lo[i] = s.centre - c.halfTicks[i];
            hi[i] = s.centre + c.halfTicks[i];
            uint160 sa = TickMath.getSqrtPriceAtTick(lo[i]);
            uint160 sb = TickMath.getSqrtPriceAtTick(hi[i]);
            uint256 w = c.weightBps[i];
            L[i] = Liq.forAmounts(spot, sa, sb, (b0 * w) / 10_000, (b1 * w) / 10_000);
            L[i] = uint128((uint256(L[i]) * 999) / 1000); // room for the manager rounding against us
            (uint256 v,) = Score.valueAtR(L[i], sa, sb, spot);
            value += v;
        }

        // stop at the cap BEFORE placing, so a tight cap leaves money idle instead of being unwound later
        (, uint256 cap) = hook.positionLimit();
        uint256 room = (cap * c.maxUtilBps) / 10_000;
        if (value > room) {
            for (uint256 i; i < LAYERS; ++i) {
                L[i] = uint128((uint256(L[i]) * room) / value);
            }
        }
        if (L[0] == 0 || L[1] == 0 || L[2] == 0) revert NothingToDo();
        for (uint256 i; i < LAYERS; ++i) {
            hook.lp(lo[i], hi[i], int256(uint256(L[i])));
        }

        // the cap depends on the SHAPE of what stands, so ask again now that it stands. this only ever trims
        (uint256 standing, uint256 cap2) = hook.positionLimit();
        uint256 room2 = (cap2 * c.maxUtilBps) / 10_000;
        if (standing > room2) {
            for (uint256 i; i < LAYERS; ++i) {
                uint256 cut = (uint256(L[i]) * (standing - room2)) / standing + 1;
                if (cut >= L[i]) revert NothingToDo(); // no room at all: the whole open is taken back with the revert
                hook.lp(lo[i], hi[i], -int256(cut));
                L[i] -= uint128(cut);
            }
        }
        emit Opened(id, s.centre, L[0], L[1], L[2]);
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

    function _snap(int24 t) internal view returns (int24) {
        int24 q = t / spacing;
        if (t < 0 && t % spacing != 0) q -= 1;
        return q * spacing;
    }

    function _abs(int24 x) internal pure returns (uint256) {
        return uint24(x < 0 ? -x : x);
    }
}
