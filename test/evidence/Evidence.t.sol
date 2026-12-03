// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {FixedPoint128} from "v4-core/libraries/FixedPoint128.sol";

import "../../src/lib/Types.sol";
import {Score} from "../../src/lib/Score.sol";
import {Wealth} from "../../src/lib/Wealth.sol";
import {AdaptiveMarketMaker} from "../../src/periphery/AdaptiveMarketMaker.sol";
import {GenericStrategy} from "../../src/periphery/GenericStrategy.sol";
import {StrategyPresets} from "../../script/lib/StrategyPresets.sol";
import {CompareRun, Moves} from "../compare/Compare.t.sol";
import {PoolId as PoolIdOf} from "v4-core/types/PoolId.sol";

// see PREREG.md. run with run.py. does nothing in a normal test run
//   EVIDENCE=A  reserve copy, frozen range, Recentre, Adaptive, invented edge
//   EVIDENCE=B  width follows swings, passive rebalance, stacked ranges, slow follower, steps aside
//   EVIDENCE=C  four that start with a deliberately useless placement and then switch, and a better unmoved range
contract EvidenceRun is CompareRun {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 constant B_EVAL = 5e15;
    uint256 constant MOST = 50e18;
    bytes32 constant CONTROL = bytes32(uint256(0xC0)); // 1000 wei of liquidity keeps a control's ticks readable

    bool setB;
    bool setC;
    bool setD; // two parked where they never trade, and three reserve copies to fill the slots
    bool rough; // the rough market run: parked, parked, reserve copy, frozen range, invented edge
    mapping(uint256 => bool) switched; // run C: has left its bad start
    uint256[5] wReserve; // the third score: against full range only, price direction out
    uint256[5] hiReserve;
    uint256[5] wPaid; // the fourth: against full range, and only as far as it made money
    uint256[5] hiPaid;

    // the three narrower ranges the contract's OLD score averaged with full range. the contract no longer has them, so
    // the harness keeps its own, placed the way the old contract placed them (+-120, 600, 1800 ticks)
    struct OldRange {
        int24 lo;
        int24 hi;
        uint256 g0;
        uint256 g1;
    }

    OldRange[3] oldRanges;
    uint160 oldOpen;
    mapping(bytes32 => bool) keptOld;
    int256 contractWorstGap; // furthest the contract's own score has been from the harness's "reserve, paid"
    uint256 compared;

    function _openOld(uint160 p) internal {
        oldOpen = p;
        int24 tick = TickMath.getTickAtSqrtPrice(p);
        int24 sp = 10;
        for (uint256 i; i < 3; ++i) {
            int24 half = i == 0 ? int24(120) : (i == 1 ? int24(600) : int24(1800));
            int24 step = (half / 4 / sp) * sp;
            if (step < sp) step = sp;
            int24 h = (half / sp) * sp;
            int24 t = tick + step / 2;
            int24 q = t / step;
            if (t < 0 && t % step != 0) q -= 1;
            int24 lo = q * step - h;
            int24 hi = q * step + h;
            bytes32 k = keccak256(abi.encode(lo, hi));
            if (!keptOld[k]) {
                keptOld[k] = true;
                replayer.modify(key, lo, hi, 1000, CONTROL);
            }
            (uint256 g0, uint256 g1) = manager.getFeeGrowthInside(key.toId(), lo, hi);
            oldRanges[i] = OldRange(lo, hi, g0, g1);
        }
    }
    AdaptiveMarketMaker adaptive;
    GenericStrategy generic;

    // the strategy's first placement, as it stood after its first check, left unmoved for ever
    struct Own {
        bool set;
        Range[] ranges;
        uint256 idle0;
        uint256 idle1;
    }

    // where the control stood when this period opened
    struct At {
        bool ready;
        uint160 p;
        uint256 value;
        uint256 token0;
        uint256[6] g0;
        uint256[6] g1;
    }

    mapping(uint256 => Own) own;
    mapping(uint256 => At) opened;

    uint256[5] wToday;
    uint256[5] wStrict;
    uint256[5] hiToday;
    uint256[5] hiStrict;
    int256[5] raw; // real return minus full range's, summed over periods, WAD
    int256[5] sumH;
    int256[5] sumOwn;
    uint256[5] counted;

    function _config() internal view override returns (Config memory cfg) {
        cfg = super._config(); // fixedRun: b is huge, so everybody stays at 1%
    }

    function test_evidence() public virtual {
        string memory which = vm.envOr("EVIDENCE", string(""));
        if (bytes(which).length == 0) return;
        setB = keccak256(bytes(which)) == keccak256("B");
        setC = keccak256(bytes(which)) == keccak256("C");
        setD = keccak256(bytes(which)) == keccak256("D");
        fixedRun = true;
        managers = 5;
        edgePerDay = 5e14; // 5bp a day, invented
        uint256 days_ = vm.envOr("EVIDENCE_DAYS", uint256(20));
        for (uint256 i; i < 5; ++i) {
            wToday[i] = wStrict[i] = hiToday[i] = hiStrict[i] = wReserve[i] = hiReserve[i] = wPaid[i] = hiPaid[i] = WAD;
        }
        for (uint256 k; k < days_; ++k) {
            this.playDay(19 - k, k);
        }
        _report();
    }

    function _report() internal {
        for (uint256 i; i < 5; ++i) {
            console2.log(
                string.concat(
                    "RESULT|", _name(i), "|", vm.toString(wToday[i]), "|", vm.toString(hiToday[i]), "|",
                    vm.toString(wStrict[i]), "|", vm.toString(hiStrict[i]), "|", vm.toString(raw[i]), "|",
                    vm.toString(counted[i]), "|", vm.toString(sumH[i]), "|", vm.toString(sumOwn[i]),
                    _third(i)
                )
            );
        }
        console2.log(string.concat("END|periods|", vm.toString(period), "|skipped|", vm.toString(skippedPokes)));
        console2.log(string.concat("CONTRACT|compared|", vm.toString(compared), "|worst gap WAD|", vm.toString(contractWorstGap)));
        _assertSolvent();
    }

    function _third(uint256 i) internal view returns (string memory) {
        return string.concat(
            "|", vm.toString(wReserve[i]), "|", vm.toString(hiReserve[i]), "|", vm.toString(wPaid[i]), "|", vm.toString(hiPaid[i])
        );
    }

    function _name(uint256 i) internal view returns (string memory) {
        if (rough) {
            return ["Parked above the price", "Parked below the price", "Reserve copy", "Frozen range", "Invented edge"][i];
        }
        if (setD) {
            return ["Parked above the price", "Parked below the price", "Copy 1", "Copy 2", "Copy 3"][i];
        }
        if (setC) {
            return [
                "Bad start, then reserve copy", "Bad start, then frozen range", "Bad start, then wide range",
                "Bad start, then Recentre", "Better unmoved range"
            ][i];
        }
        if (setB) {
            return ["Width follows swings", "Passive rebalance", "Stacked ranges", "Slow follower", "Steps aside"][i];
        }
        return ["Reserve copy", "Frozen range", "Recentre", "Adaptive", "Invented edge"][i];
    }

    function _start() internal override {
        uint256 half = 500_000e6;
        uint256 in0 = FullMath.mulDiv(FullMath.mulDiv(half, 1 << 96, truth), 1 << 96, truth);
        c.bootstrap(0, in0, half, address(this));
        moves = new Moves(c, manager, PoolIdOf.unwrap(key.toId()));
        adaptive = new AdaptiveMarketMaker(c, manager, oracle, key.toId(), key.tickSpacing);
        generic = new GenericStrategy(c, manager, oracle, key.toId(), key.tickSpacing);
        for (uint256 i; i < 5; ++i) {
            address s = address(moves);
            if (setC || setD) s = address(moves); // the rough run is setD too
            else if (setB) s = address(generic);
            else if (i == 2) s = address(generic);
            else if (i == 3) s = address(adaptive);
            ids[i] = c.openSleeve(0, s, (c.bookNav(0) * 99) / 10_000, 1e9);
        }
        if (rough) {
            _findIdle1();
            _recentre(3);
        } else if (setD) {
            // nothing to set up
        } else if (setC) {
            _findIdle1(); // the better unmoved range, at index 4, gets the invented gain
        } else if (setB) {
            StrategyPresets.Family[5] memory f = [
                StrategyPresets.Family.VolWidth, StrategyPresets.Family.PassiveRebalance, StrategyPresets.Family.Ladder,
                StrategyPresets.Family.Trend, StrategyPresets.Family.Defensive
            ];
            for (uint256 i; i < 5; ++i) {
                generic.configure(ids[i], StrategyPresets.build(f[i]));
            }
        } else {
            generic.configure(ids[2], StrategyPresets.build(StrategyPresets.Family.Recentre));
            adaptive.configure(ids[3], adaptive.defaults());
            _findIdle1(); // for the invented one, at index 4
            _recentre(1);
        }
        nextBar = _bar();
        nextPoke = _every();
    }

    // ---------------------------------------------------------------- every 15 minutes

    function _turns() internal override {
        for (uint256 i; i < 5; ++i) {
            Sleeve memory s = c.getSleeve(ids[i]);
            if (setD && i < 2) {
                if (s.ranges.length == 0) {
                    (, int24 t,,) = manager.getSlot0(key.toId());
                    centre[i] = (t / 10) * 10 + (i == 0 ? int24(20_000) : int24(-20_000));
                    _act(i, 1, 100, false);
                }
            } else if (rough) {
                // slot 2 the reserve copy, 3 the frozen range, 4 the copy that gets the invented gain
                if (s.ranges.length == 0) _act(i, 1, i == 3 ? int24(300) : TickMath.maxUsableTick(10), true);
            } else if (setD) {
                if (s.ranges.length == 0) _act(i, 1, TickMath.maxUsableTick(10), true);
            } else if (setC && i < 4 && s.strategy == address(moves)) {
                _badStart(i, s);
            } else if (s.strategy == address(moves)) {
                _holder(i, s);
            } else {
                if (s.strategy == address(adaptive)) adaptive.sample(ids[i]);
                else generic.sample(ids[i]);
                try c.run(ids[i], "") {} catch {}
            }
        }
    }

    // the three that never move: put on ONCE and never touched again. money the crash limit keeps out stays spare
    function _holder(uint256 i, Sleeve memory s) internal {
        if (s.ranges.length != 0) return;
        int24 half = i != 1 ? TickMath.maxUsableTick(10) : int24(300);
        _act(i, 1, half, true);
    }

    // run C: a one sided range far above the price, until the control has been taken from it. then the real thing
    function _badStart(uint256 i, Sleeve memory s) internal {
        if (!own[i].set) {
            if (s.ranges.length != 0) return;
            (, int24 t,,) = manager.getSlot0(key.toId());
            centre[i] = (t / 10) * 10 + 20_000;
            _act(i, 1, 100, false);
            return;
        }
        if (switched[i]) {
            if (s.ranges.length == 0) _target(i); // the first try can be refused
            return;
        }
        switched[i] = true;
        _act(i, 0, 0, false); // everything out
        if (i == 3) {
            c.setStrategy(ids[i], address(generic));
            generic.configure(ids[i], StrategyPresets.build(StrategyPresets.Family.Recentre));
        } else {
            _target(i);
        }
    }

    function _target(uint256 i) internal {
        if (i == 0) {
            centre[i] = 0;
            _act(i, 1, TickMath.maxUsableTick(10), true);
        } else {
            _recentre(i);
            _act(i, 1, i == 1 ? int24(300) : int24(1800), true);
        }
    }

    function _keepFirst(uint256 i) internal {
        Sleeve memory s = c.getSleeve(ids[i]);
        if (s.ranges.length == 0) return;
        Own storage o = own[i];
        o.set = true;
        o.idle0 = s.idle0;
        o.idle1 = s.idle1;
        for (uint256 j; j < s.ranges.length; ++j) {
            o.ranges.push(s.ranges[j]);
            replayer.modify(key, s.ranges[j].lo, s.ranges[j].hi, 1000, CONTROL);
        }
    }

    // ---------------------------------------------------------------- the maths, the same way the contract does it

    function _val(uint256 a0, uint256 a1, uint160 p) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, p, 1 << 96), p, 1 << 96) + a1;
    }

    function _controlValue(uint256 i, uint160 p) internal view returns (uint256 v, uint256 t0) {
        Own storage o = own[i];
        for (uint256 j; j < o.ranges.length; ++j) {
            Range memory r = o.ranges[j];
            (uint256 rv, uint256 rt) = Score.valueAtR(r.L, TickMath.getSqrtPriceAtTick(r.lo), TickMath.getSqrtPriceAtTick(r.hi), p);
            v += rv;
            t0 += rt;
        }
        uint256 spare = _val(o.idle0, 0, p);
        v += spare + o.idle1;
        t0 += spare;
    }

    function _openControl(uint256 i, uint160 p) internal {
        if (!own[i].set) return;
        At storage a = opened[i];
        a.ready = true;
        a.p = p;
        (a.value, a.token0) = _controlValue(i, p);
        for (uint256 j; j < own[i].ranges.length; ++j) {
            (a.g0[j], a.g1[j]) = manager.getFeeGrowthInside(key.toId(), own[i].ranges[j].lo, own[i].ranges[j].hi);
        }
    }

    // its hedged return over the period: value now plus the fees its ranges would have earned
    function _controlReturn(uint256 i, uint160 p) internal view returns (int256) {
        At storage a = opened[i];
        (uint256 v,) = _controlValue(i, p);
        for (uint256 j; j < own[i].ranges.length; ++j) {
            Range memory r = own[i].ranges[j];
            (uint256 g0, uint256 g1) = manager.getFeeGrowthInside(key.toId(), r.lo, r.hi);
            uint256 f0;
            uint256 f1;
            unchecked {
                f0 = FullMath.mulDiv(g0 - a.g0[j], r.L, FixedPoint128.Q128);
                f1 = FullMath.mulDiv(g1 - a.g1[j], r.L, FixedPoint128.Q128);
            }
            v += _val(f0, f1, p);
        }
        return Score.hedged(a.value, Score.delta(a.value, a.token0), v, Score.priceRatio(p, a.p));
    }

    // full = full range, price direction out. fullRaw = what it really made. yard = the deployed average of four
    function _bench(uint160 p) internal view returns (int256 yard, int256 full, int256 fullRaw) {
        Bench memory b = c.getBench();
        uint256 ratio = Score.priceRatio(p, b.sqrtR);
        uint128 unit = 1e24;
        int256 sum;
        {
            (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(key.toId());
            uint160 lo = TickMath.getSqrtPriceAtTick(TickMath.minUsableTick(10));
            uint160 hi = TickMath.getSqrtPriceAtTick(TickMath.maxUsableTick(10));
            (uint256 v0, uint256 t0) = Score.valueAtR(unit, lo, hi, b.sqrtR);
            (uint256 v1,) = Score.valueAtR(unit, lo, hi, p);
            uint256 f0;
            uint256 f1;
            unchecked {
                f0 = FullMath.mulDiv(g0 - b.g0, unit, FixedPoint128.Q128);
                f1 = FullMath.mulDiv(g1 - b.g1, unit, FixedPoint128.Q128);
            }
            v1 += _val(f0, f1, p);
            full = Score.hedged(v0, Score.delta(v0, t0), v1, ratio);
            fullRaw = int256(FullMath.mulDiv(v1, WAD, v0)) - int256(WAD);
            sum = full;
        }
        for (uint256 i; i < 3; ++i) {
            OldRange memory k = oldRanges[i];
            uint160 lo = TickMath.getSqrtPriceAtTick(k.lo);
            uint160 hi = TickMath.getSqrtPriceAtTick(k.hi);
            (uint256 v0, uint256 t0) = Score.valueAtR(unit, lo, hi, oldOpen);
            (uint256 v1,) = Score.valueAtR(unit, lo, hi, p);
            (uint256 g0, uint256 g1) = manager.getFeeGrowthInside(key.toId(), k.lo, k.hi);
            uint256 f0;
            uint256 f1;
            unchecked {
                f0 = FullMath.mulDiv(g0 - k.g0, unit, FixedPoint128.Q128);
                f1 = FullMath.mulDiv(g1 - k.g1, unit, FixedPoint128.Q128);
            }
            sum += Score.hedged(v0, Score.delta(v0, t0), v1 + _val(f0, f1, p), ratio);
        }
        yard = sum / 4;
    }

    // the contract runs "reserve, paid" itself now. its own number must be the one tested here
    function _compare(Vm.Log[] memory logs, uint32 id, int256 mine) internal {
        for (uint256 j; j < logs.length; ++j) {
            if (logs[j].topics[0] != keccak256("EpochSettled(uint256,uint32,int256,uint256,uint256)")) continue;
            if (uint32(uint256(logs[j].topics[2])) != id) continue;
            (int256 theirs,,) = abi.decode(logs[j].data, (int256, uint256, uint256));
            int256 gap = theirs > mine ? theirs - mine : mine - theirs;
            if (gap > contractWorstGap) contractWorstGap = gap;
            ++compared;
        }
    }

    // one step of a record, as LogicScore does it
    function _next(uint256 w, int256 x, Sleeve memory s) internal pure returns (uint256 n) {
        uint256 weight = x < 0 && s.peak > s.c ? s.peak : s.c;
        n = Wealth.step(w, x, B_EVAL, weight, MOST);
        if (x <= 0 && s.runLost != 0) {
            uint256 runs = Wealth.step(w, -int256(uint256(s.runLost)), B_EVAL, WAD, MOST);
            if (runs < n) n = runs;
        }
    }

    // ---------------------------------------------------------------- a period ends

    struct Before {
        Sleeve s;
        int256 h;
        int256 hOwn;
        uint256 value;
        bool counts;
    }

    function _periodEnd() internal override {
        if (!setB && (!setD || rough)) _inject(); // runs A, C and the rough one each have one invented gain, at index 4
        uint160 p = oracle.p();
        Before[5] memory b;
        int256 yard;
        int256 full;
        int256 fullRaw;
        bool bench = c.getBench().sqrtR != 0;
        if (bench) (yard, full, fullRaw) = _bench(p);
        for (uint256 i; i < 5; ++i) {
            b[i].s = c.getSleeve(ids[i]);
            if (!bench || b[i].s.fresh || !opened[i].ready) continue;
            b[i].counts = true;
            b[i].value = c.sleeveValue(ids[i]);
            b[i].h = Score.hedgedSegmentsSigned(
                b[i].s.v0, b[i].value, b[i].s.carry, b[i].s.token0Value, Score.priceRatio(p, b[i].s.mark)
            );
            b[i].hOwn = _controlReturn(i, p);
            // the better unmoved range: its edge was in what it first chose, so leaving it alone earns it too
            if (setC && i == 4) b[i].hOwn += int256(edgePerDay / 4);
        }
        uint256 was = hook.epoch();
        vm.recordLogs();
        try c.poke() {} catch {}
        Vm.Log[] memory logs = vm.getRecordedLogs();
        if (hook.epoch() == was) {
            ++skippedPokes;
            return;
        }
        ++period;
        for (uint256 i; i < 5; ++i) {
            if (!b[i].counts) continue;
            Sleeve memory after_ = c.getSleeve(ids[i]);
            // the 2% a year behind rule, from the contract's own running sums
            bool held = after_.lagSum < -int256(FullMath.mulDiv(2e16, after_.lagTime, 365 days));
            int256 today = b[i].h - (yard > 0 ? yard : int256(0));
            int256 strict = b[i].h - (full > b[i].hOwn ? full : b[i].hOwn);
            if (held && today > 0) today = 0;
            if (held && strict > 0) strict = 0;
            int256 reserveOnly = b[i].h - full;
            if (held && reserveOnly > 0) reserveOnly = 0;
            wReserve[i] = _next(wReserve[i], reserveOnly, b[i].s);
            if (wReserve[i] > hiReserve[i]) hiReserve[i] = wReserve[i];
            int256 paid = b[i].h - full;
            int256 made = b[i].h > 0 ? b[i].h : int256(0);
            if (paid > made) paid = made;
            if (held && paid > 0) paid = 0;
            _compare(logs, ids[i], paid);
            wPaid[i] = _next(wPaid[i], paid, b[i].s);
            if (wPaid[i] > hiPaid[i]) hiPaid[i] = wPaid[i];
            wToday[i] = _next(wToday[i], today, b[i].s);
            wStrict[i] = _next(wStrict[i], strict, b[i].s);
            if (wToday[i] > hiToday[i]) hiToday[i] = wToday[i];
            if (wStrict[i] > hiStrict[i]) hiStrict[i] = wStrict[i];
            raw[i] += int256(FullMath.mulDiv(b[i].value, WAD, b[i].s.v0)) - int256(WAD) - fullRaw;
            sumH[i] += b[i].h;
            sumOwn[i] += b[i].h - b[i].hOwn;
            ++counted[i];
        }
        _openOld(p);
        _takeAllAllowed();
        for (uint256 i; i < 5; ++i) {
            // taken right after a check, so a cut the contract forced on the first placement isnt called management
            if (!own[i].set) _keepFirst(i);
            _openControl(i, p);
        }
    }
}
