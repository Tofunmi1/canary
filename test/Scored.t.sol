// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import "../src/lib/Types.sol";
import {Fixture, Tok, MockOracle} from "./Fixture.sol";
import {TestVault} from "./helpers/TestVault.sol";

// a short of token0, settled in token1: holds token1 collateral and owes `debt0` token0, priced at the test oracle.
// redeeming only ever hands back token1, so the tokens alone dont show that it is short. it reports it
contract TestShort {
    Tok immutable t0;
    Tok immutable t1;
    MockOracle immutable oracle;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint256 public totalSupply;
    uint256 public debt0; // owed, in token0
    bool public stuck;

    constructor(Tok a, Tok b, MockOracle o) {
        (t0, t1, oracle) = (a, b, o);
    }

    function pairTokens() external view returns (address, address) {
        return (address(t0), address(t1));
    }

    function setStuck(bool v) external {
        stuck = v;
    }

    function _owedIn1(uint256 amount0) internal view returns (uint256) {
        (uint160 p,) = oracle.latest();
        return FullMath.mulDiv(FullMath.mulDiv(amount0, p, 1 << 96), p, 1 << 96);
    }

    function equity1() public view returns (uint256) {
        return t1.balanceOf(address(this)) - _owedIn1(debt0);
    }

    // put in token1 collateral and open a short worth as much. first joiner only, enough for these tests
    function join(uint256, uint256 max1, address to) external returns (uint256 shares) {
        require(totalSupply == 0, "one holder");
        t1.transferFrom(msg.sender, address(this), max1);
        (uint160 p,) = oracle.latest();
        debt0 = FullMath.mulDiv(FullMath.mulDiv(max1, 1 << 96, p), 1 << 96, p);
        // selling the borrowed token0 brought token1 in
        t1.mint(address(this), _owedIn1(debt0));
        shares = max1;
        balanceOf[to] += shares;
        totalSupply += shares;
    }

    function exposure(uint256 shares) external view returns (int256) {
        return -int256((debt0 * shares) / totalSupply);
    }

    function redeem(uint256 shares, address to, address owner) external returns (uint256) {
        require(!stuck, "stuck");
        require(owner == msg.sender);
        uint256 out = (equity1() * shares) / totalSupply;
        uint256 owedPart = (debt0 * shares) / totalSupply;
        uint256 buyBack = _owedIn1(owedPart);
        debt0 -= owedPart;
        balanceOf[owner] -= shares;
        totalSupply -= shares;
        t1.transfer(address(0xdead), buyBack);
        t1.transfer(to, out);
        return 0;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}

contract ScoredTest is Fixture {
    uint32 id;
    TestVault vault; // token1

    function setUp() public override {
        super.setUp();
        id = _open();
        vault = new TestVault(t1);
        c.allowReceipt(address(vault), true);
    }

    function _W() internal view returns (uint256) {
        return c.getSleeve(id).W;
    }

    function _idle1() internal view returns (uint256) {
        return c.getSleeve(id).idle1;
    }

    function _scored(address v, bool reports, uint16 hurdle) internal {
        c.setScoring(v, true, reports, hurdle);
    }

    // an epoch passes with the feed fresh
    function _epoch(uint256 secs) internal {
        vm.warp(vm.getBlockTimestamp() + secs);
        _syncOracle();
        c.poke();
    }

    // lend, then one poke so the epoch opens with the money already out (and so counted as at work)
    function _lendAndOpen(uint256 share) internal returns (uint256 lent) {
        lent = _idle1() / share;
        c.lend(id, address(vault), 0, lent, 0);
        _epoch(7 hours);
    }

    // ---------------------------------------------------------------- switching it on
    function test_onlyAdminOnlyApprovedOnlyWhileNobodyHolds() public {
        vm.prank(address(0xE71));
        vm.expectRevert(CanaryBase.NotAdmin.selector);
        c.setScoring(address(vault), true, false, 500);
        vm.expectRevert(CanaryBase.BadRange.selector);
        c.setScoring(address(0x1234), true, false, 500);
        c.lend(id, address(vault), 0, _idle1() / 2, 0);
        vm.expectRevert(CanaryBase.StillHeld.selector);
        c.setScoring(address(vault), true, false, 500); // the rules cant change under a holder
    }

    function test_theInsideCallsAreNotForOutsiders() public {
        bytes[3] memory calls_ = [
            abi.encodeWithSignature("trialRedeem(address,uint256)", address(vault), 0),
            abi.encodeWithSignature("refreshMarks(uint32,uint160)", id, SQRT_1),
            abi.encodeWithSignature("openBench(uint160,uint8)", SQRT_1, 0)
        ];
        for (uint256 i; i < 3; ++i) {
            (bool ok,) = HOOK.call(calls_[i]);
            assertFalse(ok);
        }
    }

    // ---------------------------------------------------------------- marking
    function test_lendingMarksByTrialAndLeavesNoTrace() public {
        _scored(address(vault), false, 500);
        uint256 value = c.sleeveValue(id);
        uint256 a = _idle1() / 2;
        c.lend(id, address(vault), 0, a, 0);
        Outside memory o = c.getOutside(id);
        assertApproxEqAbs(o.mark, a, 2);
        assertEq(o.exp0, 0);
        assertApproxEqAbs(c.sleeveValue(id), value, 2); // still part of the sleeve
        // the trial left everything where it was
        assertEq(vault.balanceOf(HOOK), o.shares);
        assertEq(vault.held(), a);
        _assertSolvent();
    }

    function test_itCanLendAlmostEverythingBecauseItIsStillScored() public {
        _scored(address(vault), false, 500);
        c.release(id, 9000);
        c.lend(id, address(vault), 0, _idle1(), 0);
        _assertSolvent();
    }

    // the whole point: a good outside position can now raise wealth
    function test_aGainAboveTheHurdleRaisesWealth() public {
        _scored(address(vault), false, 500);
        _lendAndOpen(2);
        assertGt(c.getSleeve(id).c, 0, "money outside should count as at work");
        vault.earn(vault.held() / 20); // 5% in a few hours
        _epoch(7 hours);
        assertGt(_W(), WAD);
        assertGt(c.getBook(0).escrow, 0, "and a fee, like any other gain");
        _assertSolvent();
    }

    // parking: 5% a year against a 10% hurdle earns nothing, against a 2% hurdle it earns
    function _aMonthAtFivePercent(uint16 hurdle) internal returns (uint256) {
        _scored(address(vault), false, hurdle);
        _lendAndOpen(2);
        for (uint256 i; i < 6; ++i) {
            vault.earn((vault.held() * 500 * 5 days) / (10_000 * 365 days));
            _epoch(5 days);
        }
        return _W();
    }

    function test_parkingBelowTheHurdleEarnsNothing() public {
        assertLe(_aMonthAtFivePercent(1000), WAD);
        assertEq(c.getBook(0).escrow, 0);
    }

    function test_beatingTheHurdleDoesEarn() public {
        assertGt(_aMonthAtFivePercent(200), WAD);
    }

    function test_aLossShowsAtTheNextScoring() public {
        _scored(address(vault), false, 500);
        _lendAndOpen(2);
        uint256 w = _W();
        vault.lose(vault.held() / 20);
        _epoch(7 hours);
        assertLt(_W(), w);
    }

    function test_ifTheTrialFailsItCantRaiseWealth() public {
        _scored(address(vault), false, 0);
        _lendAndOpen(2);
        uint256 mark = c.getOutside(id).mark;
        vault.earn(vault.held() / 10);
        vault.setPaused(true);
        _epoch(7 hours); // the poke still goes through
        assertLe(_W(), WAD);
        assertEq(c.getOutside(id).mark, mark);
        vault.setPaused(false);
        _epoch(7 hours);
        assertGt(_W(), WAD, "once it can be tried again the gain counts");
    }

    function test_lendingIntoSomethingThatCantBeTriedIsRefused() public {
        _scored(address(vault), false, 0);
        vault.setPaused(true);
        uint256 a = _idle1() / 2;
        vm.expectRevert(CanaryBase.BadRange.selector);
        c.lend(id, address(vault), 0, a, 0);
    }

    function test_aPokerCantStarveTheTrialWithLittleGas() public {
        _scored(address(vault), false, 0);
        _lendAndOpen(2);
        vm.warp(vm.getBlockTimestamp() + 7 hours);
        _syncOracle();
        (bool ok,) = HOOK.call{gas: 1_000_000}(abi.encodeWithSignature("poke()"));
        assertFalse(ok, "poke should refuse rather than skip the mark");
        c.poke();
    }

    function test_bringingItHomeKeepsEverythingInTheSleeve() public {
        _scored(address(vault), false, 500);
        _lendAndOpen(2);
        vault.earn(vault.held() / 10);
        uint256 held = vault.held();
        uint256 idle = _idle1();
        uint256 cash = c.getBook(0).cash1;
        uint256 w = _W();
        c.redeemOutside(id, c.getOutside(id).shares);
        assertApproxEqAbs(_idle1(), idle + held, 2);
        assertEq(c.getBook(0).cash1, cash, "nothing skimmed to the book");
        assertEq(_W(), w, "no bet is settled at redeem");
        assertEq(c.getOutside(id).mark, 0);
        _epoch(7 hours);
        assertGt(_W(), w); // the gain is scored with the epoch
        _assertSolvent();
    }

    function test_closingScoresTheMarkFirst() public {
        _scored(address(vault), false, 0);
        _lendAndOpen(2);
        vault.lose(vault.held() / 10);
        uint256 w = _W();
        c.close(id);
        assertLt(_W(), w);
        assertGt(c.parked(0, address(vault)), 0);
        _assertSolvent();
    }

    function test_depositAndExitScaleTheMark() public {
        _scored(address(vault), false, 500);
        _lendAndOpen(2);
        Outside memory a = c.getOutside(id);
        uint256 value = c.sleeveValue(id);
        uint256 u = c.getBook(0).units;
        t1.approve(address(vault), type(uint256).max);
        vault.deposit(1e21, address(this));
        vault.approve(HOOK, type(uint256).max);
        c.deposit(0, u, type(uint128).max, type(uint128).max, address(this));
        assertApproxEqRel(c.getOutside(id).mark, 2 * a.mark, 1e12);
        assertApproxEqRel(c.sleeveValue(id), 2 * value, 1e14);
        c.exit(0, u, address(this));
        assertApproxEqRel(c.getOutside(id).mark, a.mark, 1e12);
        _assertSolvent();
    }

    // THE trap: on a big move the yardstick's ranges lose, so anything that sits still "beats" them. money parked
    // outside must not grow wealth just because the market moved
    function test_parkingThroughABigMoveEarnsNothing() public {
        _scored(address(vault), false, 0);
        c.release(id, 0 + 1);
        uint256 a = _idle1();
        c.lend(id, address(vault), 0, a, 0); // all its token1. the token0 stays idle
        c.release(id, 1);
        _epoch(7 hours);
        uint256 w = _W();
        uint256 value = c.sleeveValue(id);
        assertGt(c.getOutside(id).mark * 100, value * 40, "setup: much of it should be outside");
        (uint160 now_,) = oracle.latest();
        uint160 moved = uint160((uint256(now_) * 9_487) / 10_000);
        vm.warp(vm.getBlockTimestamp() + 7 hours);
        _t(true, moved);
        _syncOracle();
        vm.recordLogs();
        c.poke();
        int256 x = _lastExcess(id);
        console2.log("parked through -10%, excess:");
        console2.logInt(x);
        console2.log("wealth before / after:", w, _W());
        // nothing in the pool, so nothing is held against the ranges. idle plus parked money standing still = zero
        assertApproxEqAbs(x, 0, 1e12);
        assertApproxEqAbs(_W(), w, w / 1e6);
    }

    // and a sleeve with nothing outside is scored exactly as it always was, idle and all
    function test_aPurePoolSleeveIsScoredAsBefore() public {
        uint256 L = _liqFor(-600, 600, c.getSleeve(id).idle0 / 2, c.getSleeve(id).idle1 / 2);
        c.run(id, abi.encode(_one(_op(-600, 600, int256(L)))));
        _epoch(7 hours);
        assertEq(c.getOutside(id).openShare, 0);
    }

    // everything outside, nothing left in the pool: not a hair of gain from the market moving
    function test_fullyOutsideScoresOnlyAgainstItsOwnRequiredReturn() public {
        TestShort s = new TestShort(t0, t1, oracle);
        c.allowReceipt(address(s), true);
        _scored(address(vault), false, 0);
        Sleeve memory sl = c.getSleeve(id);
        // turn the whole sleeve into token1 first, then lend it all
        c.run(id, abi.encode(_one(_swapOp(true, -int256(sl.idle0), TickMath.MIN_SQRT_PRICE + 1))));
        _syncOracle();
        uint256 a = _idle1();
        c.lend(id, address(vault), 0, a, 0);
        _epoch(7 hours);
        (uint160 now_,) = oracle.latest();
        vm.warp(vm.getBlockTimestamp() + 7 hours);
        _t(true, uint160((uint256(now_) * 9_487) / 10_000));
        _syncOracle();
        vm.recordLogs();
        c.poke();
        assertApproxEqAbs(_lastExcess(id), 0, 1e12);
    }

    // ---------------------------------------------------------------- the hedge
    // the sleeve holds token0 and a short of the same size outside. price jumps. returns what the epoch scored
    function _hedgedEpoch(bool reports, bool up) internal returns (int256 x, int256 expo) {
        TestShort s = new TestShort(t0, t1, oracle);
        c.allowReceipt(address(s), true);
        _scored(address(s), reports, 0);
        Sleeve memory sl = c.getSleeve(id);
        // lend exactly what the sleeve's token0 is worth: the short is then the same size as the long
        (uint160 p,) = oracle.latest();
        uint256 a = FullMath.mulDiv(FullMath.mulDiv(sl.idle0, p, 1 << 96), p, 1 << 96);
        if (a > sl.idle1) a = sl.idle1;
        c.lend(id, address(s), 0, a, 0);
        _epoch(7 hours);
        expo = c.getSleeve(id).token0Value;

        (uint160 now_,) = oracle.latest();
        uint160 moved = uint160((uint256(now_) * (up ? 10_488 : 9_487)) / 10_000); // price +10% or -10%
        vm.warp(vm.getBlockTimestamp() + 7 hours);
        // the POOL has to move too: a feed that leaves the pool behind puts the hook in degraded mode, where no gain
        // counts and the test would pass for the wrong reason
        _t(!up, moved);
        _syncOracle();
        vm.recordLogs();
        c.poke();
        x = _lastExcess(id);
    }

    function test_aReportedHedgeNetsOutInTheScore() public {
        uint256 snap = vm.snapshotState();
        (int256 up, int256 expo) = _hedgedEpoch(true, true);
        vm.revertToState(snap);
        (int256 down,) = _hedgedEpoch(true, false);
        vm.revertToState(snap);
        (int256 blindUp, int256 blindExpo) = _hedgedEpoch(false, true);
        vm.revertToState(snap);
        (int256 blindDown,) = _hedgedEpoch(false, false);

        console2.log("exposure, hedge reported / not reported:");
        console2.logInt(expo);
        console2.logInt(blindExpo);
        console2.log("score of a +10% and a -10% move, reported:");
        console2.logInt(up);
        console2.logInt(down);
        console2.log("same, not reported:");
        console2.logInt(blindUp);
        console2.logInt(blindDown);

        assertLt(_abs(expo), _abs(blindExpo) / 20, "reported: long and short net to about nothing");
        // reported: which way the price went hardly matters. blind: it is scored as a bet on direction
        assertLt(_abs(up - down), _abs(blindUp - blindDown) / 10);
    }

    // really makes money with price moves taken out, beats the ranges, and depositors still end up behind full range
    function test_realSkillFarBehindFullRangeIsNotPaid() public {
        TestShort s = new TestShort(t0, t1, oracle);
        c.allowReceipt(address(s), true);
        _scored(address(s), true, 0);
        Sleeve memory sl = c.getSleeve(id);
        (uint160 p,) = oracle.latest();
        uint256 a = FullMath.mulDiv(FullMath.mulDiv(sl.idle0, p, 1 << 96), p, 1 << 96);
        if (a > sl.idle1) a = sl.idle1;
        c.lend(id, address(s), 0, a, 0);
        _epoch(7 hours);
        int256 feesBefore = c.getSleeve(id).cumG;

        t1.mint(address(s), c.getSleeve(id).v0 / 50); // +2% from nowhere: profit no price move explains
        (uint160 now_,) = oracle.latest();
        uint160 moved = uint160((uint256(now_) * 10_488) / 10_000); // and ETH +10%, so full range made about 5%
        vm.warp(vm.getBlockTimestamp() + 7 hours);
        _t(false, moved);
        _syncOracle();
        vm.recordLogs();
        c.poke();
        assertEq(_lastExcess(id), 0, "hedged it made money, but it is about 3% behind full range: no pay");
        assertLt(c.getSleeve(id).lagSum, -0.02e18);
        assertLe(c.getSleeve(id).cumG, feesBefore);
    }

    // trade the pool to `target`
    function _t(bool zeroForOne, uint160 target) internal {
        swapRouter.swap(
            key,
            IPoolManager.SwapParams(zeroForOne, -int256(1e24), target),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
    }

    function _abs(int256 v) internal pure returns (uint256) {
        return uint256(v < 0 ? -v : v);
    }
}
