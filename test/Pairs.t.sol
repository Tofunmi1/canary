// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {CanaryBase} from "../src/CanaryBase.sol";
import {ICanaryStrategy} from "../src/interfaces/ICanaryStrategy.sol";
import {ICanary} from "../src/interfaces/ICanary.sol";
import "../src/lib/Types.sol";
import {Fixture, Tok} from "./Fixture.sol";
import {TestPair} from "./helpers/TestPair.sol";
import {TestVault} from "./helpers/TestVault.sol";

// a strategy that moves money between the pool and the outside BY ITSELF. its keeper calls it; it chains the hook's
// own entry points, each of which checks what it always checks
contract Switcher is ICanaryStrategy {
    ICanary immutable c;
    address immutable vault;
    address immutable keeper;
    int24 lo;
    int24 hi;
    uint256 L;
    bool public lendFromInside; // try the forbidden thing: lend from inside a session

    constructor(ICanary c_, address vault_) {
        c = c_;
        vault = vault_;
        keeper = msg.sender;
    }

    function setInside(bool v) external {
        lendFromInside = v;
    }

    // money from the vault onto a range, all in one transaction
    function toPool(uint32 id, int24 lo_, int24 hi_, uint256 l) external {
        require(msg.sender == keeper);
        Outside memory o = c.getOutside(id);
        if (o.shares != 0) c.redeemOutside(id, o.shares);
        c.run(id, abi.encode(lo_, hi_, int256(l)));
        (lo, hi, L) = (lo_, hi_, l);
    }

    // and back: off the range, spare token1 into the vault
    function toVault(uint32 id, uint256 amount1) external {
        require(msg.sender == keeper);
        c.run(id, abi.encode(lo, hi, -int256(L)));
        L = 0;
        c.lend(id, vault, 0, amount1, 0);
    }

    function onSession(uint32 id, address caller, bytes calldata data) external {
        require(msg.sender == address(c) && caller == address(this), "only my own runs");
        if (lendFromInside) c.lend(id, vault, 0, 1, 0);
        (int24 a, int24 b, int256 d) = abi.decode(data, (int24, int24, int256));
        c.lp(a, b, d);
    }
}

contract PairsTest is Fixture {
    uint32 id;
    TestPair pair;

    function setUp() public override {
        super.setUp();
        id = _open();
        pair = new TestPair(t0, t1);
        c.allowReceipt(address(pair), true);
    }

    function _sl() internal view returns (Sleeve memory) {
        return c.getSleeve(id);
    }

    function _lendBoth() internal returns (uint256 a0, uint256 a1) {
        a0 = _sl().idle0 / 2;
        a1 = _sl().idle1 / 2;
        c.lend(id, address(pair), a0, a1, 0);
    }

    function _home() internal {
        c.redeemOutside(id, c.getOutside(id).shares);
    }

    // ---------------------------------------------------------------- two tokens
    function test_aPairIsRecognisedAndHoldsBothCosts() public {
        assertEq(c.receiptSide(address(pair)), 3);
        uint256 i0 = _sl().idle0;
        uint256 i1 = _sl().idle1;
        (uint256 a0, uint256 a1) = _lendBoth();
        Outside memory o = c.getOutside(id);
        assertEq(o.cost0, a0);
        assertEq(o.cost1, a1);
        assertEq(_sl().idle0, i0 - a0);
        assertEq(_sl().idle1, i1 - a1);
        assertEq(t0.allowance(HOOK, address(pair)), 0);
        assertEq(t1.allowance(HOOK, address(pair)), 0);
        _assertSolvent();
    }

    function test_aPairForOtherTokensIsRefused() public {
        TestPair wrong = new TestPair(t1, t0); // the wrong way round
        vm.expectRevert(CanaryBase.BadRange.selector);
        c.allowReceipt(address(wrong), true);
    }

    function test_onlyWhatItTakesIsCounted() public {
        _lendBoth();
        _home();
        _lendBoth();
        uint256 i0 = _sl().idle0;
        uint256 i1 = _sl().idle1;
        Outside memory before = c.getOutside(id);
        // offer far more of token0 than the mix needs: only what fits is taken, only that is cost
        c.lend(id, address(pair), i0, i1 / 4, 0);
        Outside memory o = c.getOutside(id);
        assertEq(o.cost0 - before.cost0, i0 - _sl().idle0);
        assertEq(o.cost1 - before.cost1, i1 - _sl().idle1);
        assertLt(o.cost0 - before.cost0, i0);
        _assertSolvent();
    }

    function test_fewerSharesThanAskedForIsRefused() public {
        uint256 a0 = _sl().idle0 / 2;
        uint256 a1 = _sl().idle1 / 2;
        vm.expectRevert(CanaryBase.Slippage.selector);
        c.lend(id, address(pair), a0, a1, a0 + a1 + 1);
    }

    function test_aRedeemThatTakesTokensIsRefused() public {
        _lendBoth();
        pair.setBad(1);
        uint256 shares = c.getOutside(id).shares;
        vm.expectRevert();
        c.redeemOutside(id, shares);
    }

    // inside, one token turned into the other at a fair price: worth the same, so no gain and no loss
    function test_aDifferentMixWorthTheSameIsNoLoss() public {
        (uint256 a0, uint256 a1) = _lendBoth();
        uint256 w = _sl().W;
        pair.shift(-int256(a0), int256(a0)); // price is 1: swap all token0 for token1
        uint256 i1 = _sl().idle1;
        _home();
        assertEq(_sl().W, w);
        assertEq(_sl().cumG, 0);
        assertApproxEqAbs(_sl().idle1, i1 + a0 + a1, 1e9);
        _assertSolvent();
    }

    function test_aGainInAnyMixGoesToTheBook() public {
        (uint256 a0, uint256 a1) = _lendBoth();
        pair.shift(int256(a0), int256(a1)); // doubled
        uint256 i0 = _sl().idle0;
        uint256 i1 = _sl().idle1;
        uint256 cash0 = c.getBook(0).cash0;
        uint256 cash1 = c.getBook(0).cash1;
        _home();
        // the sleeve gets back what it put in by VALUE, the book the other half
        assertApproxEqAbs((_sl().idle0 - i0) + (_sl().idle1 - i1), a0 + a1, 1e9);
        assertApproxEqAbs((c.getBook(0).cash0 - cash0) + (c.getBook(0).cash1 - cash1), a0 + a1, 1e9);
        assertEq(_sl().W, WAD);
        _assertSolvent();
    }

    // one side up, the other down more: judged on the two together
    function test_aNetLossAcrossTheTwoIsCharged() public {
        (uint256 a0,) = _lendBoth();
        pair.shift(int256(a0 / 10), -int256(a0 / 2));
        _home();
        assertLt(_sl().W, WAD);
        assertApproxEqRel(uint256(-_sl().cumG), (a0 * 4) / 10, 0.01e18);
        _assertSolvent();
    }

    function test_exitAndJoinWithAPairThatCantPay() public {
        address bob = address(0xB0B);
        _fundUser(bob);
        uint256 u = c.getBook(0).units / 4;
        c.deposit(0, u, type(uint128).max, type(uint128).max, bob);
        _lendBoth();
        pair.setPaused(true);
        pair.setFull(true);
        Outside memory o = c.getOutside(id);
        uint256 total = c.getBook(0).units;
        vm.prank(bob);
        c.exit(0, u, bob);
        uint256 got = pair.balanceOf(bob);
        assertEq(got, (o.shares * u) / total);
        Outside memory z = c.getOutside(id);
        assertApproxEqAbs(z.cost0, o.cost0 - (o.cost0 * u) / total, 1);
        assertApproxEqAbs(z.cost1, o.cost1 - (o.cost1 * u) / total, 1);
        // and straight back in, paying with those same shares
        vm.startPrank(bob);
        pair.approve(HOOK, type(uint256).max);
        c.deposit(0, c.getBook(0).units / 10, type(uint128).max, type(uint128).max, bob);
        vm.stopPrank();
        _assertSolvent();
        c.close(id);
        assertEq(c.parked(0, address(pair)), pair.balanceOf(HOOK));
    }

    // ---------------------------------------------------------------- a strategy that does it by itself
    function _switcher() internal returns (Switcher sw, TestVault v) {
        v = new TestVault(t1);
        c.allowReceipt(address(v), true);
        sw = new Switcher(c, address(v));
        c.setStrategy(id, address(sw));
    }

    function test_aStrategyMovesBetweenPoolAndVaultOnItsOwn() public {
        (Switcher sw, TestVault v) = _switcher();
        uint256 L = _liqFor(-600, 600, _sl().idle0, _sl().idle1);
        sw.toPool(id, -600, 600, L);
        assertEq(_sl().ranges.length, 1);

        uint256 spare = (_sl().idle1 + 1e17) / 4;
        sw.toVault(id, spare);
        assertEq(_sl().ranges.length, 0);
        assertEq(c.getOutside(id).vault, address(v));
        assertEq(c.getOutside(id).cost1, spare);

        L = _liqFor(-600, 600, _sl().idle0, _sl().idle1 + spare);
        sw.toPool(id, -600, 600, (L * 99) / 100); // redeem and redeploy in one go
        assertEq(c.getOutside(id).shares, 0);
        assertEq(_sl().ranges.length, 1);
        _assertSolvent();
    }

    function test_onlyTheSleevesOwnStrategy() public {
        (Switcher sw, TestVault v) = _switcher();
        c.setStrategy(id, address(batch)); // not its strategy any more
        vm.expectRevert(CanaryBase.NotCurator.selector);
        sw.toVault(id, 1);
        v;
    }

    function test_notFromInsideASession() public {
        (Switcher sw,) = _switcher();
        uint256 L = _liqFor(-600, 600, _sl().idle0, _sl().idle1);
        sw.setInside(true);
        vm.expectRevert(CanaryBase.Locked.selector);
        sw.toPool(id, -600, 600, L);
    }
}
