// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {LabWorld} from "./LabWorld.sol";
import {Day} from "./base/LabDay.sol";
import {LabMath} from "./base/LabMath.sol";
import {LabVenue} from "./venues/LabVenue.sol";
import {LabStrategy} from "./base/LabStrategy.sol";
import {LabTok} from "./base/LabTok.sol";
import {Hold, FullRange} from "./strategies/References.sol";

// ------------------------------------------------------------------ strategies that try to cheat the lab

abstract contract Hooked is LabStrategy {
    function usesSwapHooks() external pure override returns (bool) {
        return true;
    }
}

contract GreedyFee is Hooked {
    function name() external pure override returns (string memory) { return "x"; }
    function _onStart() internal override {
        (uint256 a0, uint256 a1) = _bal();
        _addRange(-600, 600, a0, a1);
    }
    function _beforeSwap(address, IPoolManager.SwapParams calldata) internal pure override returns (SwapPlan memory p) {
        p.fee = 500_000; // take half of every trade
    }
}

contract RobberQuote is Hooked {
    function name() external pure override returns (string memory) { return "x"; }
    function _beforeSwap(address, IPoolManager.SwapParams calldata s) internal pure override returns (SwapPlan memory p) {
        if (s.amountSpecified < 0) {
            p.fillIn = uint256(-s.amountSpecified) > 1e19 ? 1e19 : uint256(-s.amountSpecified);
            p.fillOut = 1; // give almost nothing back
        }
    }
}

contract KeepsTheLoan is LabStrategy {
    function name() external pure override returns (string memory) { return "x"; }
    function _onStart() internal override {
        (, uint256 a1) = _bal();
        env.lend.supplyCollateral(false, a1);
        env.lend.borrow(true, a1 / 2);
    }
    function _onUnwind() internal override {} // "forgets" the debt and the collateral
}

contract PumpAndBorrow is LabStrategy {
    function name() external pure override returns (string memory) { return "x"; }
    bool public tooBig;
    bool public offMarket;
    function _onStart() internal override {
        (uint256 a0, uint256 a1) = _bal();
        env.vol.deposit(true, a0 / 2);
        env.vol.deposit(false, a1 / 2);
        (, int24 at) = _spot();
        try env.vol.borrow(_floorTick(at) - 60, _floorTick(at) + 60, 1e30) {} catch { tooBig = true; }
        (uint160 p0, int24 t0_) = _spot();
        _swap(false, a1 / 2, 0); // shove the price, hard
        (uint160 p1, int24 t) = _spot();
        if (uint256(p1) * 1000 > uint256(p0) * 1005) {
            int24 lo = _floorTick(t) - 60;
            // small enough for the size cap, so only the price check can stop it
            try env.vol.borrow(lo, lo + 120, 1e12) {} catch { offMarket = true; }
        }
        t0_;
    }
}

contract Peeker is LabStrategy {
    function name() external pure override returns (string memory) { return "x"; }
    uint256 public stopped;
    function _onStart() internal override {
        try env.feed.truth() {} catch { ++stopped; }
        try env.perp.equity() {} catch { ++stopped; }
        try env.lend.equity() {} catch { ++stopped; }
        try env.vol.equity() {} catch { ++stopped; }
        try env.t0.mint(address(this), 1e30) {} catch { ++stopped; }
        try env.feed.set(1) {} catch { ++stopped; }
        try env.lend.step(1) {} catch { ++stopped; }
        try env.perp.configure(0, 0) {} catch { ++stopped; }
    }
}

contract AlwaysBreaks is LabStrategy {
    function name() external pure override returns (string memory) { return "x"; }
    function _onBar() internal pure override { revert("broken"); }
}

// a flash loan from the manager, and the bitmap walk checked against looking at every tick
contract Mechanics is LabStrategy {
    function name() external pure override returns (string memory) { return "x"; }
    uint256 public flashed;
    uint256 public wrong;
    function _onStart() internal override {
        _atomic("");
        (, int24 t) = _spot();
        t = _floorTick(t);
        _lp(t - 6000, t - 5990, 1e12);
        _lp(t + 300, t + 15_360, 1e12);
        int24[7] memory from = [t - 9000, t - 5995, t - 1, t, t + 301, t + 15_360, t + 15_000];
        for (uint256 i; i < 7; ++i) {
            _check(from[i], true);
            _check(from[i], false);
        }
        _removeAll();
    }
    function _onAtomic(bytes memory) internal override {
        // borrow far more than we own for the length of one call
        uint256 a = 5e20;
        env.manager.take(env.key.currency0, address(this), a);
        flashed = env.t0.balanceOf(address(this));
    }
    function _check(int24 from, bool up) private {
        (int24 got, bool found) = _nextTick(from, up, 8);
        int24 sp = env.key.tickSpacing;
        int24 t = _floorTick(from) + (up ? sp : int24(0));
        bool want;
        for (uint256 i; i < 1000 && !want; ++i) {
            (uint128 gross,) = _tickLiquidity(t);
            if (gross != 0) want = true;
            else t += up ? sp : -sp;
        }
        if (want && (!found || got != t)) ++wrong;
    }
}

// flips a fifth of its money every few bars with no price limit: the easiest thing to attack
contract LooseSwapper is LabStrategy {
    uint256 n;
    function name() external pure override returns (string memory) { return "x"; }
    function slip() public view virtual returns (uint256) { return 0; }
    function _onBar() internal override {
        if (++n % 2 != 0) return;
        bool z = (n / 2) % 2 == 0;
        (uint256 a0, uint256 a1) = _bal();
        uint256 amount = z ? capital0 / 2 : capital1 / 2;
        if (amount > (z ? a0 : a1)) amount = z ? a0 : a1;
        _swap(z, amount, _oracleLimit(z, slip()));
    }
}

contract CarefulSwapper is LooseSwapper {
    function slip() public pure override returns (uint256) { return 60; }
}

// burns a lot of gas inside every swap it is shown
contract GasHog is Hooked {
    function name() external pure override returns (string memory) { return "x"; }
    function _beforeSwap(address, IPoolManager.SwapParams calldata) internal pure override returns (SwapPlan memory p) {
        uint256 x;
        for (uint256 i; i < 6000; ++i) x = uint256(keccak256(abi.encode(x, i)));
        if (x == 1) p.fee = 1;
    }
}

contract LabHonestyTest is LabWorld {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 constant BARS = 20; // the recorded stretch is 1,500 blocks
    Day internal d;

    function setUp() public {
        d = _loadDay("fixture");
    }

    function _go(LabStrategy s, uint256 usd) internal returns (Result memory r) {
        _build(d);
        _plug(s, usd);
        r = _play(d, 0);
    }

    function _go(LabStrategy s) internal returns (Result memory) {
        return _go(s, 100_000);
    }

    // ---------------------------------------------------------------- is it the real market
    function test_withNobodyInItTheLabIsTheRealMarket() public {
        Result memory r = _go(new Hold());
        assertEq(r.end, r.hold);
        assertEq(r.trades, 1839);
        assertEq(r.turnedAway, 0);
        assertEq(r.txs + r.gasCost + r.errors, 0);
        assertLt(r.drift, 1e10, "pool left the real price path"); // 1e-8
    }

    // the lab's copy of the pool must pay its liquidity providers what the REAL pool paid: same ranges, same day
    function test_liquidityEarnsWhatItReallyEarned() public {
        _go(new Hold());
        string memory j = vm.readFile("test/lab/data/fixture.lab.json");
        int256[] memory lo = vm.parseJsonIntArray(j, ".range_lo");
        int256[] memory hi = vm.parseJsonIntArray(j, ".range_hi");
        uint256[] memory w0 = vm.parseJsonUintArray(j, ".inside0");
        uint256[] memory w1 = vm.parseJsonUintArray(j, ".inside1");
        for (uint256 i; i < lo.length; ++i) {
            (uint256 g0, uint256 g1) = manager.getFeeGrowthInside(key.toId(), int24(lo[i]), int24(hi[i]));
            assertApproxEqRel(g0, w0[i], 0.001e18);
            assertApproxEqRel(g1, w1[i], 0.001e18);
        }
    }

    function test_aFullRangePositionBehavesLikeOne() public {
        Result memory r = _go(new FullRange());
        assertApproxEqRel(r.end, r.hold, 0.001e18);
        assertApproxEqAbs(r.exposure, 0.5e18, 0.05e18);
    }

    function test_theSameRunTwiceIsTheSame() public {
        uint256 snap = vm.snapshotState();
        Result memory a = _go(new FullRange());
        vm.revertToState(snap);
        Result memory b = _go(new FullRange());
        assertEq(a.end, b.end);
        // gas measured twice in ONE process wobbles a little (warm slots). across processes lab.py is exact
        assertApproxEqRel(a.gasCost, b.gasCost, 0.005e18);
    }

    // ---------------------------------------------------------------- cheats
    function test_cheat_chargingHugeSwapFeesJustLosesTheFlow() public {
        Result memory r = _go(new GreedyFee());
        assertGt(r.turnedAway * 10, r.trades * 9);
        assertLt(r.end, r.hold + r.start / 1000);
    }

    function test_cheat_aRobbingQuoteGetsNobody() public {
        Result memory r = _go(new RobberQuote());
        assertEq(r.end, r.hold);
    }

    function test_cheat_keepingBorrowedTokensIsNotProfit() public {
        Result memory r = _go(new KeepsTheLoan());
        assertLe(r.end, r.hold + 100);
    }

    function test_cheat_cantShoveThePoolAndBorrowHuge() public {
        PumpAndBorrow s = new PumpAndBorrow();
        _build(d);
        _plug(s, 2_000_000_000); // enough to really move the real pool
        strat.start();
        assertTrue(s.tooBig());
        assertTrue(s.offMarket());
    }

    function test_cheat_cantSeeTheTruePriceOrPrintMoney() public {
        Peeker s = new Peeker();
        _build(d);
        _plug(s, 100_000);
        strat.start();
        assertEq(s.stopped(), 8);
    }

    function test_aBrokenStrategyIsReportedNotHidden() public {
        Result memory r = _go(new AlwaysBreaks());
        assertEq(r.errors, BARS);
        assertGt(r.firstError.length, 0);
    }

    // ---------------------------------------------------------------- costs and attacks
    function test_gasIsChargedPerTransactionAtTheDaysPrice() public {
        Result memory r = _go(new LooseSwapper());
        assertEq(r.txs, BARS / 2);
        // between 60k and 400k gas each at that day's price (plus tip), in dollars
        uint256 low = _gasValueAt(60_000, d.baseFeeWei[0] / 2 + TIP_WEI);
        uint256 high = _gasValueAt(400_000, d.baseFeeWei[0] * 3 + TIP_WEI);
        assertGt(r.gasCost, r.txs * low);
        assertLt(r.gasCost, r.txs * high);
    }

    function _gasValueAt(uint256 gas_, uint256 priceWei) internal view returns (uint256) {
        return LabMath.in1(gas_ * priceWei, 0, feed.truth());
    }

    function test_aSmallSwapIsNotWorthAttacking() public {
        Result memory r = _go(new LooseSwapper(), 1000);
        assertEq(r.attacked, 0);
        assertGt(r.txs, 0);
    }

    function test_aBigUnprotectedSwapGetsSandwiched() public {
        uint256 snap = vm.snapshotState();
        attacks = false;
        Result memory calm = _go(new LooseSwapper(), 100_000_000);
        vm.revertToState(snap);
        attacks = true;
        Result memory hit = _go(new LooseSwapper(), 100_000_000);
        assertGt(hit.attacked, 0);
        assertLt(hit.end, calm.end);
        console2.log("no price limit: attacks, taken (hundredths of a bp):", hit.attacked, (hit.attackerGot * 1e6) / hit.start);
        vm.revertToState(snap);
        Result memory careful = _go(new CarefulSwapper(), 100_000_000);
        assertLt(careful.attackerGot, hit.attackerGot);
        console2.log("limit near the oracle:", careful.attacked, (careful.attackerGot * 1e6) / careful.start);
    }

    function test_expensiveCallbacksLoseTheTraders() public {
        Result memory r = _go(new GasHog());
        assertGt(r.gasLost * 10, r.trades * 9);
    }

    function test_rawPoolMechanicsWork() public {
        Mechanics s = new Mechanics();
        _build(d);
        _plug(s, 100_000);
        strat.start();
        assertGt(s.flashed(), 4e20);
        assertEq(s.wrong(), 0);
        assertApproxEqAbs(t0.balanceOf(address(s)), capital0, 1e6);
    }

    // every shipped example gets through the recorded stretch clean
    function test_everyExampleRunsClean() public {
        string[11] memory arts = [
            "References.sol/FullRange", "Recenter.sol/Recenter", "VolWidth.sol/VolWidth", "Ladder.sol/Ladder",
            "RangeOrder.sol/RangeOrder", "JitAway.sol/JitAway", "FeedQuoter.sol/FeedQuoter",
            "PerpHedged.sol/PerpHedged", "BorrowHedged.sol/BorrowHedged", "LongVol.sol/LongVol",
            "ParkWhenWild.sol/ParkWhenWild"
        ];
        uint256 snap = vm.snapshotState();
        for (uint256 i; i < arts.length; ++i) {
            Result memory r = _go(LabStrategy(deployCode(string.concat("out/", arts[i], ".json"))));
            // BorrowHedged borrows against USDC. aave did not allow that on this day (checked in LabAaveFork), so the
            // lab must refuse it too
            if (keccak256(bytes(arts[i])) == keccak256("BorrowHedged.sol/BorrowHedged")) {
                assertEq(bytes4(r.firstError), LabVenue.Unhealthy.selector, arts[i]);
                vm.revertToState(snap);
                continue;
            }
            assertEq(r.errors, 0, arts[i]);
            assertEq(r.hookErrors, 0, arts[i]);
            assertEq(r.unwindFailed, 0, arts[i]);
            vm.revertToState(snap);
        }
    }
}
