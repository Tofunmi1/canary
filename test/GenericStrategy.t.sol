// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Vm} from "forge-std/Vm.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {GenericStrategy} from "../src/periphery/GenericStrategy.sol";
import {StrategyPresets as P} from "../script/lib/StrategyPresets.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// every family, run on the real hook, checked for the behaviour that makes it that family
contract GenericStrategyTest is Fixture {
    using PoolIdLibrary for *;

    GenericStrategy g;
    address keeper = address(0xBEEF);

    function setUp() public override {
        super.setUp();
        g = new GenericStrategy(c, manager, oracle, key.toId(), 60);
    }

    function _start(P.Family f) internal returns (uint32 id) {
        id = _open();
        c.setStrategy(id, address(g));
        g.configure(id, P.build(f));
        _go(id);
    }

    function _go(uint32 id) internal {
        vm.prank(keeper); // a stranger runs it
        c.run(id, "");
    }

    function _tryGo(uint32 id) internal returns (bool ok) {
        vm.prank(keeper);
        try c.run(id, "") {
            return true;
        } catch (bytes memory err) {
            assertEq(bytes4(err), GenericStrategy.NothingToDo.selector, "failed for another reason");
        }
    }

    // move the market, let the feed follow, an hour passes
    function _drift(bool down, uint256 amt) internal {
        vm.warp(vm.getBlockTimestamp() + 61 minutes);
        _swap(down, amt);
        _syncOracle();
    }

    function _ranges(uint32 id) internal view returns (Range[] memory) {
        return c.getSleeve(id).ranges;
    }

    function _idleShare(uint32 id) internal view returns (uint256) {
        Sleeve memory s = c.getSleeve(id);
        return ((s.idle0 + s.idle1) * 10_000) / c.sleeveValue(id); // price is near 1 in these tests
    }

    function _mid(Range memory r) internal pure returns (int24) {
        return (r.lo + r.hi) / 2;
    }

    // ----------------------------------------------------------------
    function test_everyFamilyDeploysAndSurvivesAMarket() public {
        _boot();
        uint256 snap = vm.snapshotState();
        for (uint256 f; f < P.COUNT; ++f) {
            vm.revertToState(snap);
            uint32 id = _start(P.Family(f));
            assertGt(_ranges(id).length, 0, P.name(P.Family(f)));
            for (uint256 i; i < 8; ++i) {
                _drift(i % 4 < 2, 4e19);
                _tryGo(id); // either it moves or it says there is nothing to do. never anything else
                if (i % 3 == 2) c.poke();
            }
            _assertSolvent();
        }
    }

    function test_static_neverMoves() public {
        uint32 id = _start(P.Family.Static);
        for (uint256 i; i < 4; ++i) {
            _drift(true, 5e19);
            assertFalse(_tryGo(id));
        }
    }

    function test_recentre_followsThePriceButNotEveryWiggle() public {
        uint32 id = _start(P.Family.Recentre);
        int24 first = _mid(_ranges(id)[0]);
        _drift(true, 1e18);
        assertFalse(_tryGo(id), "moved for nothing");
        _drift(true, 1.2e20); // about 2.4%, past half of the half width
        assertTrue(_tryGo(id));
        assertLt(_mid(_ranges(id)[0]), first - 150);
        assertLt(_idleShare(id), 400); // it swapped, so nearly everything is at work
    }

    function test_cooldown_stopsAStrangerFromChurningIt() public {
        uint32 id = _start(P.Family.Recentre);
        _swap(true, 1.2e20);
        _syncOracle();
        vm.warp(vm.getBlockTimestamp() + 10 minutes);
        _syncOracle();
        assertFalse(_tryGo(id));
        vm.warp(vm.getBlockTimestamp() + 1 hours);
        _syncOracle();
        assertTrue(_tryGo(id));
    }

    function test_volWidth_widensWhenTheFeedGetsJumpy() public {
        uint32 id = _start(P.Family.VolWidth);
        int24 w0 = _ranges(id)[0].hi - _ranges(id)[0].lo;
        for (uint256 i; i < 12; ++i) {
            vm.warp(vm.getBlockTimestamp() + 10 minutes);
            _swap(i % 2 == 0, 5e19);
            _syncOracle();
            g.sample(id);
        }
        vm.warp(vm.getBlockTimestamp() + 1 hours);
        _syncOracle();
        _tryGo(id);
        assertGt(_ranges(id)[0].hi - _ranges(id)[0].lo, w0 * 2);
    }

    function test_passiveRebalance_putsTheLeftoverBesideThePriceAndNeverSwaps() public {
        uint32 id = _start(P.Family.PassiveRebalance);
        _drift(true, 9e19); // price falls: the base range now holds mostly token0
        vm.recordLogs();
        assertTrue(_tryGo(id));
        assertEq(_poolSwaps(), 0, "it swapped");
        Range[] memory r = _ranges(id);
        assertEq(r.length, 2);
        int24 t = _tick();
        bool oneSided;
        for (uint256 i; i < r.length; ++i) {
            if (r[i].lo > t || r[i].hi <= t) oneSided = true; // sits entirely on one side
        }
        assertTrue(oneSided);
    }

    function _poolSwaps() internal returns (uint256 n) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 sig = keccak256("Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)");
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == sig) ++n;
        }
    }

    function test_singleSided_onlyEverSitsAboveThePrice() public {
        uint32 id = _start(P.Family.SingleSided);
        for (uint256 i; i < 4; ++i) {
            assertGt(_ranges(id)[0].lo, _tick() - 60);
            _drift(true, 1.2e20);
            _tryGo(id);
        }
    }

    function test_rangeOrder_flipsSidesAfterItFills() public {
        uint32 id = _start(P.Family.RangeOrder);
        bool wasAbove = _ranges(id)[0].lo > _tick();
        _drift(!wasAbove, 1.5e20); // run the price through the order
        assertTrue(_tryGo(id));
        Range[] memory r = _ranges(id);
        assertEq(r.length, 1);
        assertTrue((r[0].lo > _tick()) != wasAbove, "did not change side");
    }

    function test_ladder_placesThreeRanges() public {
        uint32 id = _start(P.Family.Ladder);
        Range[] memory r = _ranges(id);
        assertEq(r.length, 3);
    }

    function test_skewed_keepsMoreToken0ThanTheEvenOne() public {
        _boot();
        uint256 snap = vm.snapshotState();
        uint32 id = _start(P.Family.Recentre);
        _drift(true, 1.2e20);
        _tryGo(id);
        uint256 even = _token0Share(id);
        vm.revertToState(snap);
        id = _start(P.Family.Skewed);
        _drift(true, 1.2e20);
        _tryGo(id);
        assertGt(_token0Share(id), even + 500);
    }

    // token0 share of the sleeve in bps, off the score's own exposure number
    function _token0Share(uint32 id) internal view returns (uint256) {
        Sleeve memory s = c.getSleeve(id);
        return (uint256(s.token0Value) * 10_000) / c.sleeveValue(id);
    }

    function test_trend_centreLagsThePrice() public {
        uint32 id = _start(P.Family.Trend);
        for (uint256 i; i < 4; ++i) {
            _drift(true, 5e19);
            _tryGo(id);
        }
        (,,,,, int24 centre,) = g.state(id);
        assertGt(centre, _tick() + 100); // the price is well below where it centres
    }

    function test_defensive_stepsAsideAndComesBack() public {
        uint32 id = _start(P.Family.Defensive);
        for (uint256 i; i < 8; ++i) {
            vm.warp(vm.getBlockTimestamp() + 10 minutes);
            _swap(i % 2 == 0, 7e19);
            _syncOracle();
            g.sample(id);
        }
        _swap(true, 3e19);
        _syncOracle();
        assertTrue(_tryGo(id));
        assertEq(_ranges(id).length, 0, "still in");
        for (uint256 i; i < 40; ++i) {
            vm.warp(vm.getBlockTimestamp() + 10 minutes);
            _syncOracle();
            g.sample(id);
        }
        assertTrue(_tryGo(id));
        assertGt(_ranges(id).length, 0, "never came back");
        _assertSolvent();
    }

    // every family ends each session inside the stress cap, which is what positionLimit is for
    function test_narrowShapesTrimThemselvesUnderTheCap() public {
        uint32 id = _start(P.Family.RangeOrder); // a narrow one sided order, the lowest cap of all
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.ranges.length, 1);
        assertGt(s.idle0 + s.idle1, 0); // it could not put everything on
    }

    function test_positionLimitOnlyDuringASession() public {
        vm.expectRevert();
        c.positionLimit();
    }

    // ---------------------------------------------------------------- who may do what
    function test_onlyTheCuratorConfigures() public {
        uint32 id = _open();
        GenericStrategy.Config memory cf = P.build(P.Family.Static);
        vm.prank(keeper);
        vm.expectRevert(GenericStrategy.NotCurator.selector);
        g.configure(id, cf);
    }

    function test_badSettingsAreRefused() public {
        uint32 id = _open();
        GenericStrategy.Config memory cf = P.build(P.Family.Ladder);
        cf.legs[0].weight = 9000; // adds up past 100%
        vm.expectRevert(GenericStrategy.BadConfig.selector);
        g.configure(id, cf);
        cf = P.build(P.Family.Static);
        delete cf.legs;
        vm.expectRevert(GenericStrategy.BadConfig.selector);
        g.configure(id, cf);
        cf = P.build(P.Family.Static);
        cf.half = 10;
        vm.expectRevert(GenericStrategy.BadConfig.selector);
        g.configure(id, cf);
    }

    function test_onlyTheHookRunsItAndUnconfiguredDoesNothing() public {
        vm.expectRevert(GenericStrategy.NotHook.selector);
        g.onSession(1, address(this), "");
        uint32 id = _open();
        c.setStrategy(id, address(g));
        vm.expectRevert(GenericStrategy.NotConfigured.selector);
        c.run(id, "");
    }
}
