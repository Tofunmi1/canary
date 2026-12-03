// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";

import "../../src/lib/Types.sol";
import {ICanary} from "../../src/interfaces/ICanary.sol";
import {ICanaryStrategy} from "../../src/interfaces/ICanaryStrategy.sol";
import {Liq} from "../../src/lib/Liq.sol";
import {Fixture, Tok, MockOracle} from "../Fixture.sol";
import {ReplayRouter} from "../lab/base/ReplayRouter.sol";
import {Day, DayReader} from "../lab/base/LabDay.sol";

// the manager comparison, see PREREG.md. run with run.py, not part of the normal suite

// one contract for every manager. data = (what, half width in ticks, centre tick)
//   0 take it all out        1 put everything on centre +- half, swapping to half and half first if `half` < 0
//   2 all into token0        3 all into token1
contract Moves is ICanaryStrategy {
    using StateLibrary for IPoolManager;

    ICanary immutable hook;
    IPoolManager immutable manager;
    bytes32 immutable pool;
    address immutable boss;

    constructor(ICanary h, IPoolManager m, bytes32 id) {
        (hook, manager, pool, boss) = (h, m, id, msg.sender);
    }

    function onSession(uint32 id, address caller, bytes calldata data) external {
        require(msg.sender == address(hook) && caller == boss);
        (uint8 what, int24 half, int24 centre, bool balance) = abi.decode(data, (uint8, int24, int24, bool));
        Sleeve memory s = hook.getSleeve(id);
        for (uint256 i; i < s.ranges.length; ++i) {
            hook.lp(s.ranges[i].lo, s.ranges[i].hi, -int256(uint256(s.ranges[i].L)));
        }
        if (what == 2 || what == 3) {
            (int256 a0, int256 a1) = hook.inventory();
            (, int24 t) = _spot();
            if (what == 2 && a1 > 1e4) hook.swap(false, -a1, TickMath.getSqrtPriceAtTick(t + 50));
            if (what == 3 && a0 > 1e12) hook.swap(true, -a0, TickMath.getSqrtPriceAtTick(t - 50));
            return;
        }
        if (what != 1) return;
        if (balance) _balance();
        _add(centre - half, centre + half);
    }

    function _spot() internal view returns (uint160 p, int24 t) {
        (p, t,,) = manager.getSlot0(PoolIdOf.wrap(pool));
    }

    function _balance() internal {
        (int256 a0, int256 a1) = hook.inventory();
        (uint160 p, int24 t) = _spot();
        uint256 v0 = FullMath.mulDiv(FullMath.mulDiv(uint256(a0), p, 1 << 96), p, 1 << 96);
        uint256 v1 = uint256(a1);
        if (v0 > v1 + v1 / 50) {
            uint256 sell = (uint256(a0) * (v0 - v1)) / (2 * v0);
            if (sell != 0) hook.swap(true, -int256(sell), TickMath.getSqrtPriceAtTick(t - 50));
        } else if (v1 > v0 + v0 / 50) {
            uint256 sell = (v1 - v0) / 2;
            if (sell != 0) hook.swap(false, -int256(sell), TickMath.getSqrtPriceAtTick(t + 50));
        }
    }

    function _add(int24 lo, int24 hi) internal {
        (int256 a0, int256 a1) = hook.inventory();
        (uint160 p,) = _spot();
        uint256 l = Liq.forAmounts(
            p, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), uint256(a0), uint256(a1)
        );
        l = (l * 999) / 1000;
        if (l == 0) return;
        hook.lp(lo, hi, int256(l));
        (uint256 inPool, uint256 cap) = hook.positionLimit();
        if (inPool > cap) hook.lp(lo, hi, -int256(l - (l * cap * 998) / (inPool * 1000)));
    }
}

import {PoolId as PoolIdOf} from "v4-core/types/PoolId.sol";

contract CompareRun is Fixture {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 constant Q96 = 1 << 96;
    uint256 constant BAR = 75; // blocks between a managers turns
    uint256 constant PERIOD = 1800; // blocks per poke, 6 hours
    uint256 constant DAY_BLOCKS = 7200;
    uint24 constant PROTOCOL = 125; // every recorded day had the protocol take 1/4 of 5bp
    uint256 constant FUND_USD = 1_000_000e6;

    // 0 idle, 1 wide, 2 narrow, 3 momentum, 4 made up skilled (full range plus an invented gain)
    uint256 constant IDLE = 0;
    uint256 constant WIDE = 1;
    uint256 constant NARROW = 2;
    uint256 constant MOMENTUM = 3;
    uint256 constant SKILLED = 4;

    ReplayRouter replayer;
    Moves moves;

    bool fixedRun; // sleeves held at 1%
    uint256 managers; // 4 or 5
    uint256 edgePerDay; // the invented gain, WAD a day

    uint32[5] ids;
    int24[5] centre;
    bool[5] placed;
    uint256[5] weight; // share of the fund each held when the period opened
    uint256 idle1Slot; // of the skilled sleeve
    uint160 truth; // where the market really is, after the shift
    uint160 lastOpen; // truth at the last period start, for momentum
    uint256 period;
    uint256 gblock; // blocks since the start of the joined run
    uint256 nextBar;
    uint256 nextPoke;
    uint256 t0Time;
    int24 shift; // ticks added to the current days prices

    uint256 refused;
    uint256 skippedPokes;

    // every recorded position that is currently in the pool
    struct Pos {
        int24 lo;
        int24 hi;
        bytes32 salt;
        uint256 L;
    }

    Pos[] book_;
    mapping(bytes32 => uint256) idx; // index + 1

    function setUp() public override {}

    function _cfg() internal pure override returns (Config memory cfg) {
        cfg = super._cfg();
        cfg.feePhi = 0; // every method compared before manager fees
        cfg.baseFee = 375; // + the protocols 125 = the real 5bp
        cfg.minBond = 1e8;
    }

    function _config() internal view virtual returns (Config memory cfg) {
        cfg = _cfg();
        if (fixedRun) {
            cfg.b = 1e30; // wealth stays where it is, so everybody stays at 1%
            cfg.mCap = 1e18;
        }
    }

    function test_compare() public {
        if (!vm.envOr("CMP", false)) return;
        fixedRun = vm.envOr("CMP_FIXED", false);
        managers = vm.envOr("CMP_SKILLED", false) ? 5 : 4;
        edgePerDay = vm.envOr("CMP_EDGE_BP", uint256(5)) * 1e14;
        uint256 days_ = vm.envOr("CMP_DAYS", uint256(20));
        for (uint256 k; k < days_; ++k) {
            this.playDay(19 - k, k); // its own call, so the days data is freed afterwards
        }
        console2.log("END periods", period, refused, skippedPokes);
        for (uint256 i; i < managers; ++i) {
            Sleeve memory s = c.getSleeve(ids[i]);
            console2.log("WEALTH", i, s.W);
        }
        _assertSolvent();
    }

    // ================================================================ moving prices

    function _sqrtShift() internal view returns (uint256) {
        return TickMath.getSqrtPriceAtTick(shift);
    }

    function _price(uint256 p) internal view returns (uint160) {
        return uint160(FullMath.mulDiv(p, _sqrtShift(), Q96));
    }

    // token1 amounts stay, token0 amounts shrink as token0 gets dearer, L goes with 1/sqrt
    function _amount0(uint256 a) internal view returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a, Q96, _sqrtShift()), Q96, _sqrtShift());
    }

    function _liq(uint256 L) internal view returns (uint256) {
        return FullMath.mulDiv(L, Q96, _sqrtShift());
    }

    function _ticks(int256 lo, int256 hi) internal view returns (int24 a, int24 b) {
        int256 min_ = TickMath.minUsableTick(10);
        int256 max_ = TickMath.maxUsableTick(10);
        lo += shift;
        hi += shift;
        if (lo < min_) lo = min_;
        if (hi > max_) hi = max_;
        return (int24(lo), int24(hi));
    }

    function _recorded(int256 lo0, int256 hi0, int256 dL, bytes32 salt) internal {
        (int24 lo, int24 hi) = _ticks(lo0, hi0);
        if (lo >= hi || dL == 0) {
            return;
        }
        bytes32 k = keccak256(abi.encode(lo, hi, salt));
        uint256 i = idx[k];
        if (i == 0) {
            book_.push(Pos(lo, hi, salt, 0));
            i = book_.length;
            idx[k] = i;
        }
        Pos storage p = book_[i - 1];
        if (dL > 0) {
            uint256 add = _liq(uint256(dL));
            if (add == 0) return;
            p.L += add;
            replayer.modify(key, lo, hi, int256(add), salt);
        } else {
            uint256 cut = _liq(uint256(-dL));
            if (cut > p.L) cut = p.L; // rounding, or a range that had to be clamped
            if (cut == 0) return;
            p.L -= cut;
            replayer.modify(key, lo, hi, -int256(cut), salt);
        }
    }

    function _clearRecorded() internal {
        for (uint256 i = book_.length; i > 0; --i) {
            Pos memory p = book_[i - 1];
            if (p.L != 0) replayer.modify(key, p.lo, p.hi, -int256(p.L), p.salt);
            delete idx[keccak256(abi.encode(p.lo, p.hi, p.salt))];
            book_.pop();
        }
    }

    // ================================================================ one day

    function playDay(uint256 name, uint256 k) external {
        require(msg.sender == address(this));
        Day memory d = DayReader.load(string.concat("test/lab/data/raw/day", vm.toString(name), ".lab.json"));
        require(d.protocolDiv == 4, "protocol setting changed");

        if (k == 0) {
            _build(d);
        } else {
            // start this day where the last one ended
            int24 want = TickMath.getTickAtSqrtPrice(truth) - TickMath.getTickAtSqrtPrice(d.startPrice);
            shift = ((want + (want >= 0 ? int24(5) : int24(-5))) / 10) * 10;
            _clearRecorded();
            gblock = k * DAY_BLOCKS;
            vm.warp(t0Time + gblock * 12);
        }
        for (uint256 i; i < d.seedL.length; ++i) {
            _recorded(d.seedLo[i], d.seedHi[i], int256(d.seedL[i]), bytes32(uint256(i < d.ownSeeds ? 0 : 1)));
        }
        uint256 o;
        // answers from before the day are old news, only the last of them is the feed at its start
        while (o + 1 < d.oracleBlock.length && d.oracleBlock[o + 1] < d.first) ++o;
        oracle.set(_price(d.oraclePrice[o]));
        ++o;
        truth = _price(d.startPrice);
        _arbitrage();
        if (k == 0) _start();

        for (uint256 e; e < d.kind.length; ++e) {
            uint256 b = k * DAY_BLOCKS + (d.blockNo[e] - d.first);
            o = _clockTo(d, k, o, b);
            if (d.kind[e] == 1) {
                _recorded(d.lo[e], d.hi[e], d.dL[e], 0);
            } else if (d.kind[e] == 0 && d.amountIn[e] != 0) {
                // (flash loan donations are left out: the hook refuses donations)
                bool z = d.zeroForOne[e] == 1;
                _trade(z, z ? _amount0(d.amountIn[e]) : d.amountIn[e], z ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1);
                truth = _price(d.price[e]);
                _arbitrage();
            }
        }
        _clockTo(d, k, o, (k + 1) * DAY_BLOCKS);
    }

    // run the managers turns and the pokes that come before block b, with the feed as it was then
    // turns every _bar blocks, a poke every _every. the website export uses finer ones
    function _bar() internal pure virtual returns (uint256) {
        return BAR;
    }

    function _every() internal pure virtual returns (uint256) {
        return PERIOD;
    }

    function _clockTo(Day memory d, uint256 k, uint256 o, uint256 b) internal returns (uint256) {
        while (nextBar <= b) {
            uint256 at_ = nextBar;
            o = _feedTo(d, k, o, at_);
            gblock = at_;
            vm.warp(t0Time + at_ * 12);
            if (at_ >= nextPoke) {
                _periodEnd();
                nextPoke += _every();
            }
            _turns();
            nextBar += _bar();
        }
        o = _feedTo(d, k, o, b);
        if (b > gblock) {
            gblock = b;
            vm.warp(t0Time + b * 12);
        }
        return o;
    }

    function _feedTo(Day memory d, uint256 k, uint256 o, uint256 upTo) internal returns (uint256) {
        while (o < d.oracleBlock.length) {
            uint256 ob = d.oracleBlock[o] < d.first ? k * DAY_BLOCKS : k * DAY_BLOCKS + (d.oracleBlock[o] - d.first);
            if (ob > upTo) break;
            oracle.setAt(_price(d.oraclePrice[o]), t0Time + ob * 12);
            ++o;
        }
        return o;
    }

    function _build(Day memory d) internal {
        t0Time = d.timestamp;
        vm.warp(t0Time);
        manager = IPoolManager(vm.deployCode("out/PoolManager.sol/PoolManager.json", abi.encode(address(this))));
        Tok a = new Tok();
        Tok b = new Tok();
        (t0, t1) = address(a) < address(b) ? (a, b) : (b, a);
        key = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), LPFeeLibrary.DYNAMIC_FEE_FLAG, 10, IHooks(HOOK));
        oracle = new MockOracle();
        oracle.set(d.startPrice);
        _deployHook(_config());
        manager.initialize(key, d.startPrice);
        hook.syncBaseFee();
        manager.setProtocolFeeController(address(this));
        manager.setProtocolFee(key, PROTOCOL | (PROTOCOL << 12));
        replayer = new ReplayRouter(manager);
        t0.mint(address(replayer), 1e40);
        t1.mint(address(replayer), 1e40);
        _fundUser(address(this));
        truth = d.startPrice;
    }

    // the fund, then the managers, each with just under 1% of it
    function _start() internal virtual {
        uint256 half = FUND_USD / 2;
        uint256 in0 = FullMath.mulDiv(FullMath.mulDiv(half, Q96, truth), Q96, truth);
        c.bootstrap(0, in0, half, address(this));
        moves = new Moves(c, manager, PoolIdOf.unwrap(key.toId()));
        for (uint256 i; i < managers; ++i) {
            ids[i] = c.openSleeve(0, address(moves), (c.bookNav(0) * 99) / 10_000, 1e9);
        }
        if (managers == 5) _findIdle1();
        lastOpen = truth;
        nextBar = BAR;
        nextPoke = PERIOD;
    }

    // ================================================================ market

    function _trade(bool z, uint256 amountIn, uint160 limit) internal returns (bool) {
        try replayer.swap(key, IPoolManager.SwapParams(z, -int256(amountIn), limit), ReplayRouter.Want(0, 0, 0)) {
            return true;
        } catch {
            return false;
        }
    }

    // pulls the pool back to the real price whenever the gap beats the fee. same idea as the lab
    function _arbitrage() internal {
        uint256 f = truth;
        (uint160 cur,,,) = manager.getSlot0(key.toId());
        bool z = cur > f;
        uint256 gap = ((z ? cur - f : f - cur) * 2e6) / f;
        if (gap <= 500) return;
        uint160 target = uint160((f * (z ? 2e6 + 250 : 2e6 - 250)) / 2e6);
        _trade(z, 1e30, target);
    }

    // ================================================================ managers

    function _inRange(uint256 i, int24 half) internal view returns (bool) {
        (, int24 t,,) = manager.getSlot0(key.toId());
        return t > centre[i] - half && t < centre[i] + half;
    }

    function _act(uint256 i, uint8 what, int24 half, bool balance) internal returns (bool) {
        try c.run(ids[i], abi.encode(what, half, centre[i], balance)) {
            return true;
        } catch {
            ++refused;
            return false;
        }
    }

    function _recentre(uint256 i) internal {
        (, int24 t,,) = manager.getSlot0(key.toId());
        centre[i] = ((t + (t >= 0 ? int24(5) : int24(-5))) / 10) * 10;
    }

    // every 15 minutes: only the two range managers ever need to do anything
    function _turns() internal virtual {
        _rangeTurn(WIDE, 1800);
        _rangeTurn(NARROW, 60);
    }

    function _rangeTurn(uint256 i, int24 half) internal {
        if (!c.getSleeve(ids[i]).active) return;
        if (placed[i] && _inRange(i, half)) return;
        int24 was = centre[i];
        _recentre(i);
        if (_act(i, 1, half, true)) placed[i] = true;
        else centre[i] = was;
    }

    // ================================================================ a period ends

    function _periodEnd() internal virtual {
        if (managers == 5) _inject();

        Sleeve[5] memory before;
        for (uint256 i; i < managers; ++i) before[i] = c.getSleeve(ids[i]);
        uint256 dt = block.timestamp - c.getBench().openedAt;
        uint256 was = hook.epoch();
        try c.poke() {} catch {}
        if (hook.epoch() == was) {
            ++skippedPokes;
            return;
        }
        ++period;
        for (uint256 i; i < managers; ++i) {
            if (before[i].fresh) continue;
            Sleeve memory s = c.getSleeve(ids[i]);
            // this periods real return against full range, back out of the contracts own fading sum
            int256 gap = s.lagSum - (before[i].lagSum * int256(30 days)) / int256(30 days + dt);
            console2.log(string.concat(
                "ROW ", vm.toString(period), " ", vm.toString(i), " ", vm.toString(weight[i]), " ", vm.toString(gap), " ", vm.toString(s.W)
            ));
        }
        _takeAllAllowed();
        _newPeriodMoves();
        uint256 nav = c.bookNav(0);
        for (uint256 i; i < managers; ++i) {
            weight[i] = FullMath.mulDiv(c.getSleeve(ids[i]).v0, WAD, nav);
        }
    }

    // every manager takes all the money canary lets it have
    function _takeAllAllowed() internal {
        for (uint256 i; i < managers; ++i) {
            Sleeve memory s = c.getSleeve(ids[i]);
            uint256 nav = c.bookNav(0);
            uint256 cap = (((s.W * 1e16) / WAD) * nav) / WAD;
            uint256 target = (cap * 995) / 1000;
            if (target <= s.v0 + cap / 500) continue;
            try c.fund(ids[i], target - s.v0) {
                placed[i] = false;
            } catch {
                ++refused;
            }
        }
    }

    function _newPeriodMoves() internal {
        // the invented one holds what the passive money holds: one full range position, new money put in with it
        if (managers == 5) {
            centre[SKILLED] = 0;
            _act(SKILLED, 1, TickMath.maxUsableTick(10), true);
        }
        // momentum: all in on whatever went up
        _act(MOMENTUM, truth > lastOpen ? 2 : 3, 0, false);
        lastOpen = truth;
        // new money in the wide one goes into the SAME range, it only moves when price leaves it
        if (!placed[WIDE] && _inRange(WIDE, 1800)) {
            if (_act(WIDE, 1, 1800, true)) placed[WIDE] = true;
        }
    }

    // ================================================================ the invented one

    // where its idle token1 is kept, so the made up gain can be put there. found, not assumed
    function _findIdle1() internal {
        uint32 id = ids[SKILLED];
        uint256 want = c.getSleeve(id).idle1;
        vm.record();
        c.getSleeve(id);
        (bytes32[] memory reads,) = vm.accesses(HOOK);
        for (uint256 i; i < reads.length; ++i) {
            if (uint256(vm.load(HOOK, reads[i])) != want) continue;
            vm.store(HOOK, reads[i], bytes32(want + 7));
            bool hit = c.getSleeve(id).idle1 == want + 7;
            vm.store(HOOK, reads[i], bytes32(want));
            if (hit) {
                idle1Slot = uint256(reads[i]);
                return;
            }
        }
        revert("idle1 slot not found");
    }

    // MADE UP. real tokens arrive in the sleeve from nowhere, a quarter of the daily edge each period
    function _inject() internal {
        Sleeve memory s = c.getSleeve(ids[SKILLED]);
        if (s.fresh) return;
        uint256 gain = FullMath.mulDiv(s.v0, edgePerDay / 4, WAD);
        t1.mint(HOOK, gain);
        vm.store(HOOK, bytes32(idle1Slot), bytes32(s.idle1 + gain));
    }
}
