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
import {CanaryBase} from "../../src/CanaryBase.sol";
import {AdaptiveMarketMaker} from "../../src/periphery/AdaptiveMarketMaker.sol";
import {GenericStrategy} from "../../src/periphery/GenericStrategy.sol";
import {StrategyPresets} from "../../script/lib/StrategyPresets.sol";
import {CompareRun} from "../compare/Compare.t.sol";

// data for the website: ONE recorded day played through the real hook with three real strategy contracts, written as
// one json line per snapshot / event. the market is real (recorded), the fund is simulated.
// run it with app/export.sh. does nothing in a normal test run
contract ExportRun is CompareRun {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 constant N = 3;
    address constant PROBE = address(0xEE01);

    AdaptiveMarketMaker adaptive;
    GenericStrategy generic;

    string out;
    uint256 paidIn0; // what the depositor put in, for "just holding"
    uint256 paidIn1;
    uint128 fullL; // the same money as one full range position
    uint256 fullG0;
    uint256 fullG1;
    uint256 myUnits;

    function _bar() internal pure override returns (uint256) {
        return 25; // 5 minutes
    }

    function _every() internal pure override returns (uint256) {
        return 300; // scored every hour
    }

    function _config() internal view override returns (Config memory cfg) {
        cfg = super._config();
        cfg.feePhi = 2e17; // manager fees on, the site shows them
        cfg.runLossPerDay = 5e13; // as deployed
    }

    function test_export() public {
        uint256 day = vm.envOr("EXPORT_DAY", uint256(999));
        if (day == 999) return;
        out = string.concat("app/public/data/day", vm.toString(day), ".jsonl");
        vm.writeFile(out, "");
        this.playDay(day, 0); // its last turn writes the closing snapshot
        _assertSolvent();
    }

    // ================================================================ the fund

    function _start() internal override {
        uint256 half = 500_000e6;
        uint256 in0 = FullMath.mulDiv(FullMath.mulDiv(half, 1 << 96, truth), 1 << 96, truth);
        uint256 b0 = t0.balanceOf(address(this));
        uint256 b1 = t1.balanceOf(address(this));
        myUnits = c.bootstrap(0, in0, half, address(this));
        paidIn0 = b0 - t0.balanceOf(address(this));
        paidIn1 = b1 - t1.balanceOf(address(this));
        fullL = uint128(myUnits);
        (fullG0, fullG1) = manager.getFeeGrowthGlobals(key.toId());

        adaptive = new AdaptiveMarketMaker(c, manager, oracle, key.toId(), key.tickSpacing);
        generic = new GenericStrategy(c, manager, oracle, key.toId(), key.tickSpacing);
        managers = N;
        for (uint256 i; i < N; ++i) {
            address s = i == 0 ? address(adaptive) : address(generic);
            ids[i] = c.openSleeve(0, s, (c.bookNav(0) * 99) / 10_000, 1e9);
        }
        adaptive.configure(ids[0], adaptive.defaults());
        generic.configure(ids[1], StrategyPresets.build(StrategyPresets.Family.Recentre));
        generic.configure(ids[2], StrategyPresets.build(StrategyPresets.Family.PassiveRebalance));

        vm.writeLine(out, string.concat(
            '{"t":"meta","day":', vm.toString(vm.envUint("EXPORT_DAY")), ',"start":', vm.toString(block.timestamp),
            ',"every":3600,"strategies":[',
            _who(0, "Adaptive", "AdaptiveMarketMaker"), ",", _who(1, "Recentre", "GenericStrategy"), ",",
            _who(2, "Passive rebalance", "GenericStrategy"), "]}"
        ));
        nextBar = _bar();
        nextPoke = _every();
    }

    function _who(uint256 i, string memory name, string memory code) internal view returns (string memory) {
        return string.concat('{"id":', vm.toString(ids[i]), ',"name":"', name, '","contract":"', code, '"}');
    }

    // ================================================================ every 5 minutes: keepers, then a snapshot

    function _turns() internal override {
        for (uint256 i; i < N; ++i) {
            if (i == 0) adaptive.sample(ids[0]);
            else generic.sample(ids[i]);
            try c.run(ids[i], "") {
                _event("moved", ids[i], "");
            } catch (bytes memory why) {
                string memory r = _reason(bytes4(why));
                if (bytes(r).length != 0) _event("refused", ids[i], string.concat(',"reason":"', r, '"'));
            }
        }
        _frame();
    }

    // "nothing to do" is the strategy resting, not news
    function _reason(bytes4 sel) internal pure returns (string memory) {
        if (sel == AdaptiveMarketMaker.NothingToDo.selector || sel == GenericStrategy.NothingToDo.selector) return "";
        if (sel == AdaptiveMarketMaker.PoolAway.selector) return "PoolAway";
        if (sel == CanaryBase.OverCap.selector) return "OverCap";
        if (sel == CanaryBase.Leaked.selector) return "Leaked";
        if (sel == CanaryBase.RunLossLimit.selector) return "RunLossLimit";
        if (sel == CanaryBase.Deviation.selector) return "Deviation";
        if (sel == CanaryBase.Overspent.selector) return "Overspent";
        return "Other";
    }

    // ================================================================ every hour: score, then fund what was earned

    function _periodEnd() internal override {
        Sleeve[] memory before = new Sleeve[](N);
        for (uint256 i; i < N; ++i) before[i] = c.getSleeve(ids[i]);
        vm.recordLogs();
        try c.poke() {}
        catch {
            vm.getRecordedLogs();
            return;
        }
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 j; j < logs.length; ++j) {
            _scored(logs[j]);
        }
        for (uint256 i; i < N; ++i) _topUp(ids[i]);
    }

    function _scored(Vm.Log memory l) internal {
        if (l.topics[0] == keccak256("EpochSettled(uint256,uint32,int256,uint256,uint256)")) {
            uint32 id = uint32(uint256(l.topics[2]));
            (int256 x, uint256 w, uint256 used) = abi.decode(l.data, (int256, uint256, uint256));
            Sleeve memory s = c.getSleeve(id);
            // the longer limit: further behind full range than allowed = no gains count
            bool held = s.lagSum < -int256(FullMath.mulDiv(2e16, s.lagTime, 365 days));
            _event("scored", id, string.concat(
                ',"x":', vm.toString(x / 1e10), ',"w":', vm.toString(w / 1e12), ',"used":', vm.toString(used / 1e12),
                ',"behind":', vm.toString(s.lagSum / 1e12), ',"held":', held ? "true" : "false"
            ));
        } else if (l.topics[0] == keccak256("FeeCharged(uint32,uint256,uint256)")) {
            (uint256 value,) = abi.decode(l.data, (uint256, uint256));
            _event("fee", uint32(uint256(l.topics[1])), string.concat(',"value":', vm.toString(value)));
        }
    }

    // a curator takes what its wealth allows
    function _topUp(uint32 id) internal {
        Sleeve memory s = c.getSleeve(id);
        uint256 cap = (((s.W * 1e16) / WAD) * c.bookNav(0)) / WAD;
        uint256 target = (cap * 995) / 1000;
        if (target <= s.v0 + cap / 100) return;
        try c.fund(id, target - s.v0) {
            _event("funded", id, string.concat(',"value":', vm.toString(target - s.v0)));
        } catch {}
    }

    // ================================================================ writing

    function _event(string memory kind, uint32 id, string memory more) internal {
        vm.writeLine(out, string.concat(
            '{"t":"event","time":', vm.toString(block.timestamp), ',"kind":"', kind, '","id":', vm.toString(id), more, "}"
        ));
    }

    // all money is USDC with 6 decimals. prices are USDC per ETH, same units
    function _usd(uint160 p) internal pure returns (uint256) {
        return _worth(1e18, 0, p);
    }

    function _worth(uint256 a0, uint256 a1, uint160 p) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, p, 1 << 96), p, 1 << 96) + a1;
    }

    // what the depositor would really walk away with: leave, count, undo
    function _walkAway(uint160 p) internal returns (uint256 v, uint256 w0, uint256 w1) {
        uint256 snap = vm.snapshotState();
        uint256 a0 = t0.balanceOf(PROBE);
        uint256 a1 = t1.balanceOf(PROBE);
        c.exit(0, myUnits, PROBE);
        w0 = t0.balanceOf(PROBE) - a0;
        w1 = t1.balanceOf(PROBE) - a1;
        v = _worth(w0, w1, p);
        vm.revertToStateAndDelete(snap);
    }

    function _fullRange(uint160 p) internal view returns (uint256) {
        (uint256 v,) = Score.valueAtR(
            fullL, TickMath.getSqrtPriceAtTick(TickMath.minUsableTick(10)),
            TickMath.getSqrtPriceAtTick(TickMath.maxUsableTick(10)), p
        );
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(key.toId());
        return v + _worth(
            FullMath.mulDiv(g0 - fullG0, fullL, FixedPoint128.Q128),
            FullMath.mulDiv(g1 - fullG1, fullL, FixedPoint128.Q128), p
        );
    }

    function _frame() internal {
        uint160 p = oracle.p();
        (uint160 spot,,,) = manager.getSlot0(key.toId());
        (uint256 mine, uint256 w0, uint256 w1) = _walkAway(p);
        string memory head = string.concat(
            '{"t":"frame","time":', vm.toString(block.timestamp), ',"price":', vm.toString(_usd(p)),
            ',"pool":', vm.toString(_usd(spot))
        );
        string memory fund = string.concat(
            ',"fund":{"nav":', vm.toString(c.bookNav(0)), ',"mine":', vm.toString(mine),
            ',"mineEth":', vm.toString(_worth(w0, 0, p)), ',"mineUsdc":', vm.toString(w1),
            ',"fullRange":', vm.toString(_fullRange(p)), ',"hold":', vm.toString(_worth(paidIn0, paidIn1, p)), "}"
        );
        string memory sleeves = _sleeve(ids[0], p);
        for (uint256 i = 1; i < N; ++i) sleeves = string.concat(sleeves, ",", _sleeve(ids[i], p));
        vm.writeLine(out, string.concat(head, fund, ',"sleeves":[', sleeves, "]}"));
    }

    function _sleeve(uint32 id, uint160 p) internal view returns (string memory) {
        Sleeve memory s = c.getSleeve(id);
        string memory ranges;
        uint256 inPool;
        for (uint256 j; j < s.ranges.length; ++j) {
            Range memory r = s.ranges[j];
            (uint256 v, uint256 eth) = Score.valueAtR(
                r.L, TickMath.getSqrtPriceAtTick(r.lo), TickMath.getSqrtPriceAtTick(r.hi), p
            );
            inPool += v;
            ranges = string.concat(
                ranges, j == 0 ? "" : ",", '{"lo":', vm.toString(_usd(TickMath.getSqrtPriceAtTick(r.lo))),
                ',"hi":', vm.toString(_usd(TickMath.getSqrtPriceAtTick(r.hi))), ',"v":', vm.toString(v),
                ',"eth":', vm.toString(eth), "}"
            );
        }
        uint256 allowed = (((s.W * 1e16) / WAD) * c.bookNav(0)) / WAD;
        return string.concat(
            '{"id":', vm.toString(id), ',"value":', vm.toString(c.sleeveValue(id)), ',"inPool":', vm.toString(inPool),
            ',"allowed":', vm.toString(allowed), ',"w":', vm.toString(s.W / 1e12), ',"ranges":[', ranges, "]}"
        );
    }
}
