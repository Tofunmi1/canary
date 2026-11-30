// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {Score} from "../src/lib/Score.sol";
import {GenericStrategy} from "../src/periphery/GenericStrategy.sol";
import {StrategyPresets as Presets_} from "../script/lib/StrategyPresets.sol";
import {Liq} from "../src/lib/Liq.sol";
import {ICanary} from "../src/interfaces/ICanary.sol";
import {ICanaryStrategy} from "../src/interfaces/ICanaryStrategy.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// strategy lab, session version. real 15 minute ETH/BTC closes drive the feed, arbitrage pulls the pool after it,
// retail pays the fees. every strategy is a real ICanaryStrategy on the real hook, and every run is compared with the
// same path without a sleeve. not in the normal suite: forge test --match-contract StrategyLab -vv

// puts the sleeve on one range of +-half around the pool price. with swapping on it first trades the inventory to
// about half and half, which the old design could not do
contract OldLabStrategy is ICanaryStrategy {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for *;

    ICanary immutable hook;
    IPoolManager immutable manager;
    address immutable lab;
    PoolId immutable pid;

    constructor(ICanary h, IPoolManager m, PoolId pid_) {
        hook = h;
        manager = m;
        pid = pid_;
        lab = msg.sender;
    }

    function onSession(uint32 id, address caller, bytes calldata data) external {
        require(msg.sender == address(hook) && caller == lab);
        (int24 half, bool balance) = abi.decode(data, (int24, bool));
        Sleeve memory s = hook.getSleeve(id);
        for (uint256 i; i < s.ranges.length; ++i) {
            hook.lp(s.ranges[i].lo, s.ranges[i].hi, -int256(uint256(s.ranges[i].L)));
        }
        if (balance) _balance();
        _add(half);
    }

    function _spot() internal view returns (uint160 p, int24 t) {
        (p, t,,) = manager.getSlot0(pid);
    }

    function _balance() internal {
        (int256 a0, int256 a1) = hook.inventory();
        (uint160 p, int24 t) = _spot();
        uint256 v0 = FullMath.mulDiv(FullMath.mulDiv(uint256(a0), p, 1 << 96), p, 1 << 96);
        uint256 v1 = uint256(a1);
        if (v0 > v1 + v1 / 100) {
            uint256 sell = (uint256(a0) * (v0 - v1)) / (2 * v0);
            if (sell != 0) hook.swap(true, -int256(sell), TickMath.getSqrtPriceAtTick(t - 60));
        } else if (v1 > v0 + v0 / 100) {
            uint256 sell = (v1 - v0) / 2;
            if (sell != 0) hook.swap(false, -int256(sell), TickMath.getSqrtPriceAtTick(t + 60));
        }
    }

    function _add(int24 half) internal {
        (int256 a0, int256 a1) = hook.inventory();
        (uint160 p, int24 t) = _spot();
        int24 c = ((t + (t >= 0 ? int24(30) : int24(-30))) / 60) * 60;
        uint256 l = Liq.forAmounts(
            p, TickMath.getSqrtPriceAtTick(c - half), TickMath.getSqrtPriceAtTick(c + half), uint256(a0), uint256(a1)
        );
        l = (l * 999) / 1000;
        if (l != 0) hook.lp(c - half, c + half, int256(l));
    }
}

contract StrategyLab is Fixture {
    bool constant FULL_SIZE = false; // false = the real clip, as deployed. true for the offline yardstick comparison

    using StateLibrary for IPoolManager;
    using PoolIdLibrary for *;

    struct Plan {
        string name;
        int24 half;
        int24 trigger; // 0 = never moves
        bool balance; // swap to rebalance when moving
    }

    struct Out {
        uint256 wealth;
        uint256 navPerUnit;
        uint256 moves;
        uint256 failed;
        int256 cumG;
    }

    OldLabStrategy strat;
    GenericStrategy gen;
    bool generic; // GENERIC=true: the ten presets of the one generic strategy instead of the hand written plans
    int24 feedTick;
    uint256 epochs;
    uint256 pokeEvery;
    uint256 retailPct;
    uint256 constant RETAIL_SIZE = 2e19;
    string tag; // run label in the output

    // LAB_FULL_SIZE: with the real clip the sleeves lose wealth, shrink to nothing, and their later returns say nothing.
    // to compare yardsticks offline they have to stay full size, so the clip is set so wide that wealth barely moves
    function _cfg() internal pure override returns (Config memory cfg) {
        cfg = super._cfg();
        if (FULL_SIZE) cfg.b = 1e18;
    }

    function _plans() internal pure returns (Plan[] memory p) {
        p = new Plan[](10);
        p[0] = Plan("static60", 60, 0, false);
        p[1] = Plan("static120", 120, 0, false);
        p[2] = Plan("static300", 300, 0, false);
        p[3] = Plan("static600", 600, 0, false);
        p[4] = Plan("static1200", 1200, 0, false);
        p[5] = Plan("static1800", 1800, 0, false);
        p[6] = Plan("eager300", 300, 75, true);
        p[7] = Plan("lazy300", 300, 225, true);
        p[8] = Plan("eager120", 120, 60, true);
        p[9] = Plan("lazy600", 600, 450, true);
    }

    // ---------------------------------------------------------------- market
    function _arbitrage() internal {
        // a rational arbitrageur: trades only while the gap beats the 0.3% fee, and stops where it no longer does
        for (uint256 it; it < 3; ++it) {
            uint160 feed = TickMath.getSqrtPriceAtTick(feedTick);
            (uint160 cur,,,) = manager.getSlot0(key.toId());
            bool zfo = cur > feed;
            uint256 ratio = Score.priceRatio(cur, feed);
            uint256 gap = zfo ? ratio - WAD : WAD - ratio;
            if (gap <= 0.003e18) return;
            uint160 target = uint160(zfo ? (uint256(feed) * 10015) / 10000 : (uint256(feed) * 9985) / 10000);
            if (zfo ? target >= cur : target <= cur) return;
            swapRouter.swap(key, IPoolManager.SwapParams(zfo, -int256(1e28), target), PoolSwapTest.TestSettings(false, false), "");
        }
    }

    function _market(int256[] memory rt, int256[] memory rv, uint256 st, uint256 e) internal {
        vm.warp(vm.getBlockTimestamp() + 15 minutes); // not block.timestamp, the optimiser caches it
        feedTick = int24(rt[st + e + 1] - rt[st]);
        oracle.set(TickMath.getSqrtPriceAtTick(feedTick));
        _arbitrage();
        int256 n = 1 + rv[st + e + 1] / 100;
        if (n > 8) n = 8;
        for (uint256 k; k < uint256(n); ++k) {
            _swap(uint256(keccak256(abi.encode(st, e, k))) % 2 == 0, (RETAIL_SIZE * retailPct) / 100);
        }
        _arbitrage();
    }

    // ---------------------------------------------------------------- what the yardstick is made of
    // the four component returns of the running epoch at the feed price, worked out the same way the hook does it
    function _components(uint160 p) internal view returns (int256[4] memory h) {
        Bench memory b = c.getBench();
        uint256 ratio = Score.priceRatio(p, b.sqrtR);
        h[0] = _fullRet(b, p, ratio);
        for (uint256 i; i < 3; ++i) h[i + 1] = _bandRet(b.bands[i], b.sqrtR, p, ratio);
    }

    function _fullRet(Bench memory b, uint160 p, uint256 ratio) internal view returns (int256) {
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(key.toId());
        unchecked {
            g0 -= b.g0;
            g1 -= b.g1;
        }
        return _ret(-887220, 887220, b.sqrtR, p, ratio, g0, g1);
    }

    function _bandRet(Band memory b, uint160 open_, uint160 p, uint256 ratio) internal view returns (int256) {
        (uint256 g0, uint256 g1) = manager.getFeeGrowthInside(key.toId(), b.lo, b.hi);
        unchecked {
            g0 -= b.g0;
            g1 -= b.g1;
        }
        return _ret(b.lo, b.hi, open_, p, ratio, g0, g1);
    }

    function _ret(int24 lo, int24 hi, uint160 open_, uint160 p, uint256 ratio, uint256 g0, uint256 g1)
        internal
        pure
        returns (int256)
    {
        uint160 a = TickMath.getSqrtPriceAtTick(lo);
        uint160 z = TickMath.getSqrtPriceAtTick(hi);
        (uint256 v0, uint256 t0) = Score.valueAtR(1e24, a, z, open_);
        (uint256 v1,) = Score.valueAtR(1e24, a, z, p);
        uint256 f0 = FullMath.mulDiv(g0, 1e24, 1 << 128);
        v1 += FullMath.mulDiv(g1, 1e24, 1 << 128) + FullMath.mulDiv(FullMath.mulDiv(f0, p, 1 << 96), p, 1 << 96);
        return Score.hedged(v0, Score.delta(v0, t0), v1, ratio);
    }

    // ---------------------------------------------------------------- one run
    function _poke(uint32 id) internal {
        if (!c.pokeDue()) return;
        uint160 p = TickMath.getSqrtPriceAtTick(feedTick);
        int256[4] memory h;
        bool scored = id != 0 && c.getBench().sqrtR != 0 && !c.getSleeve(id).fresh;
        if (scored) h = _components(p);
        vm.recordLogs();
        c.poke();
        if (scored) _logEpoch(h, id);
    }

    function _logEpoch(int256[4] memory h, uint32 id) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 sig = keccak256("EpochSettled(uint256,uint32,int256,uint256,uint256)");
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != sig || uint256(logs[i].topics[2]) != id) continue;
            (int256 x,, uint256 exec) = abi.decode(logs[i].data, (int256, uint256, uint256));
            console2.log(string.concat("X ", tag, _four(h), " ", vm.toString(x), " ", vm.toString(exec)));
        }
    }

    function _four(int256[4] memory h) internal pure returns (string memory) {
        return string.concat(" ", vm.toString(h[0]), " ", vm.toString(h[1]), " ", vm.toString(h[2]), " ", vm.toString(h[3]));
    }

    function _planName(uint256 i) internal view returns (string memory) {
        return generic ? Presets_.name(Presets_.Family(i)) : _plans()[i].name;
    }

    // the generic strategy: a keeper samples every bar and tries a session. NothingToDo is the normal answer
    function _keeper(uint32 id, Out memory o) internal {
        gen.sample(id);
        try c.run(id, "") {
            o.moves++;
        } catch (bytes memory err) {
            if (bytes4(err) != GenericStrategy.NothingToDo.selector) {
                o.failed++;
                console2.log(string.concat("E ", tag, " ", vm.toString(bytes32(bytes4(err)))));
            }
        }
    }

    function _move(uint32 id, Plan memory pl, Out memory o) internal {
        if (generic) {
            _keeper(id, o);
            return;
        }
        Sleeve memory s = c.getSleeve(id);
        if (s.ranges.length != 0) {
            if (pl.trigger == 0) return;
            int24 centre = (s.ranges[0].lo + s.ranges[0].hi) / 2;
            int24 off = _tick() > centre ? _tick() - centre : centre - _tick();
            if (off <= pl.trigger) return;
            o.moves++;
        }
        try c.run(id, abi.encode(pl.half, pl.balance && s.ranges.length != 0)) {} catch (bytes memory err) {
            o.failed++;
            console2.log(string.concat("E ", pl.name, " ", vm.toString(bytes32(bytes4(err)))));
        }
    }

    // planIdx 255 = no sleeve, the control
    function _run(uint256 planIdx, int256[] memory rt, int256[] memory rv, uint256 st) internal returns (Out memory o) {
        feedTick = 0;
        _boot();
        uint32 id;
        Plan memory pl;
        if (planIdx != 255) {
            pl = _plans()[planIdx];
            id = c.openSleeve(0, generic ? address(gen) : address(strat), 3e18, MIN_BOND);
            if (generic) gen.configure(id, Presets_.build(Presets_.Family(planIdx)));
            _move(id, pl, o);
        }
        for (uint256 e; e < epochs; ++e) {
            _market(rt, rv, st, e);
            if ((e + 1) % pokeEvery == 0) _poke(id);
            if (id != 0) _move(id, pl, o);
        }
        if (id != 0) {
            Sleeve memory s = c.getSleeve(id);
            o.wealth = s.W;
            o.cumG = s.cumG;
        }
        o.navPerUnit = (c.bookNav(0) * WAD) / c.getBook(0).units;
    }

    function _windows(string memory asset, uint256 chunk) internal {
        string memory j = vm.readFile(string.concat("test/vectors/real/", asset, "15.json"));
        int256[] memory rt = vm.parseJsonIntArray(j, ".ticks");
        int256[] memory rv = vm.parseJsonIntArray(j, ".vol");
        epochs = vm.envOr("REAL_EPOCHS", uint256(672));
        pokeEvery = vm.envOr("POKE_EVERY", uint256(16));
        retailPct = vm.envOr("RETAIL_PCT", uint256(25));
        strat = new OldLabStrategy(c, manager, key.toId());
        gen = new GenericStrategy(c, manager, oracle, key.toId(), 60);
        generic = vm.envOr("GENERIC", false);
        uint256 per = vm.envOr("REAL_PER_CHUNK", uint256(2));
        uint256 stride = vm.envOr("REAL_STRIDE", uint256(1344));
        uint256 snap = vm.snapshotState();
        for (uint256 k = chunk * per; k < (chunk + 1) * per; ++k) {
            uint256 st = k * stride;
            if (st + epochs + 1 >= rt.length) break;
            vm.revertToState(snap);
            tag = "";
            Out memory ctrl = _run(255, rt, rv, st);
            for (uint256 i; i < 10; ++i) {
                vm.revertToState(snap);
                tag = string.concat(asset, " ", vm.toString(st), " ", _planName(i));
                Out memory o = _run(i, rt, rv, st);
                _logRun(o, ctrl, rt[st + epochs] - rt[st]);
            }
        }
        vm.revertToState(snap);
    }

    function _logRun(Out memory o, Out memory ctrl, int256 ret) internal view {
        int256 rel = ((int256(o.navPerUnit) - int256(ctrl.navPerUnit)) * 1e8) / int256(ctrl.navPerUnit);
        string memory a = string.concat("W ", tag, " ", vm.toString(ret), " ", vm.toString(o.wealth / 1e12), " ", vm.toString(rel));
        console2.log(string.concat(a, " ", vm.toString(o.moves), " ", vm.toString(o.failed), " ", vm.toString(o.cumG)));
    }

    function test_lab_eth_0() public { _windows("eth", 0); }
    function test_lab_eth_1() public { _windows("eth", 1); }
    function test_lab_eth_2() public { _windows("eth", 2); }
    function test_lab_eth_3() public { _windows("eth", 3); }
    function test_lab_eth_4() public { _windows("eth", 4); }
    function test_lab_eth_5() public { _windows("eth", 5); }
    function test_lab_btc_0() public { _windows("btc", 0); }
    function test_lab_btc_1() public { _windows("btc", 1); }
    function test_lab_btc_2() public { _windows("btc", 2); }
    function test_lab_btc_3() public { _windows("btc", 3); }
    function test_lab_btc_4() public { _windows("btc", 4); }
    function test_lab_btc_5() public { _windows("btc", 5); }
}
