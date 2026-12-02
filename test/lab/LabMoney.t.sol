// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabWorld} from "./LabWorld.sol";
import {Env} from "./base/LabStrategy.sol";
import {Day} from "./base/LabDay.sol";
import {LabStrategy} from "./base/LabStrategy.sol";
import {LabMath} from "./base/LabMath.sol";

// a strategy the test drives by hand
contract Puppet is LabStrategy {
    function name() external pure override returns (string memory) { return "puppet"; }

    function doSwap(bool z, uint256 a) external { _swap(z, a, 0); }
    function doLp(int24 lo, int24 hi, int256 dL) external { _lp(lo, hi, dL); }
    function pending(int24 lo, int24 hi) external view returns (uint256, uint256) { return _pendingFees(lo, hi); }
    function clear() external { _removeAll(); }

    // anything else, as the account the venues know
    function exec(address to, bytes calldata data) external {
        (bool ok, bytes memory why) = to.call(data);
        if (!ok) {
            assembly {
                revert(add(why, 32), mload(why))
            }
        }
    }
}

contract LabMoneyTest is LabWorld {
    Puppet p;

    // arithmetic tests want a market that stands perfectly still: one deep full range position, price exactly 1
    function _stillDay() internal pure returns (Day memory d) {
        d.startPrice = SQRT_1;
        d.ownSeeds = 0;
        d.seedLo = new int256[](1);
        d.seedHi = new int256[](1);
        d.seedL = new uint256[](1);
        (d.seedLo[0], d.seedHi[0], d.seedL[0]) = (-887_220, 887_220, 1e22);
        d.baseFeeWei = new uint256[](1);
        d.aave0 = new uint256[](5);
        d.aave1 = new uint256[](5);
        uint256[5] memory a = [uint256(0), 0, 8000, 8000, 500];
        for (uint256 i; i < 5; ++i) {
            d.aave0[i] = a[i];
            d.aave1[i] = a[i];
        }
    }

    function setUp() public {
        _build(_stillDay());
        p = new Puppet();
        strat = p;
        lend.open(address(p));
        perp.open(address(p));
        vol.open(address(p));
        t0.mint(address(p), 1e19);
        t1.mint(address(p), 1e19);
        p.init(Env(manager, key, t0, t1, feed, lend, perp, vol, HOOK_AT));
        hook.plug(p);
        perp.configure(0, 0);
    }

    function _venue(address v, bytes memory d) internal {
        p.exec(v, d);
    }

    // ---------------------------------------------------------------- borrowed liquidity
    function test_vol_borrowAndRepayAtOnceCostsNothing() public {
        _venue(address(vol), abi.encodeCall(vol.deposit, (false, 5e18)));
        _venue(address(vol), abi.encodeCall(vol.deposit, (true, 100))); // the 1 wei each way that rounds against you
        uint256 before = _equity();
        _venue(address(vol), abi.encodeCall(vol.borrow, (-300, 300, 3e20)));
        assertApproxEqAbs(_equity(), before, 10);
        _venue(address(vol), abi.encodeCall(vol.repay, (0)));
        assertApproxEqAbs(_equity(), before, 10);
        assertLe(_equity(), before); // rounding goes against the borrower
        assertEq(vol.loanCount(), 0);
        assertEq(vol.lentL(), 0);
    }

    // the premium must be 1.2x what a REAL position of the same size and range collects in the pool
    function test_vol_premiumIsOnePointTwoTimesRealFees() public {
        p.doLp(-600, 600, 1e20);
        _venue(address(vol), abi.encodeCall(vol.deposit, (false, 5e18)));
        _venue(address(vol), abi.encodeCall(vol.borrow, (-600, 600, 1e20)));
        Result memory r;
        for (uint256 i; i < 40; ++i) {
            _trader(i % 2 == 0, 5e18, r);
        }
        (uint256 f0, uint256 f1) = p.pending(-600, 600);
        assertGt(f0, 0);
        assertGt(f1, 0);
        (uint160 spot,,,) = _slot0();
        (uint256 base0, uint256 base1) = LabMath.amountsAt(spot, -600, 600, 1e20);
        (uint256 o0, uint256 o1) = vol.owed(0);
        assertApproxEqRel(o0 - base0, (f0 * 12) / 10, 1e12);
        assertApproxEqRel(o1 - base1, (f1 * 12) / 10, 1e12);
    }

    // owing a position is long convexity: with the 10% buffer no PRICE move can sink it. the premium can
    function test_vol_premiumEatsTheBufferAndClosesYou() public {
        _venue(address(vol), abi.encodeCall(vol.deposit, (false, 1e18)));
        _venue(address(vol), abi.encodeCall(vol.deposit, (true, 100)));
        _venue(address(vol), abi.encodeCall(vol.borrow, (-60, 60, 1e21)));
        for (uint256 i; i < 4; ++i) {
            feed.set(uint160((uint256(SQRT_1) * (80 + i * 15)) / 100)); // price 0.64 .. 1.56
            vol.step();
        }
        feed.set(SQRT_1);
        vol.step();
        assertEq(vol.liquidations(), 0);
        vol.configure(20_000_000); // an absurd premium, so a few swaps are enough
        Result memory r;
        for (uint256 i; i < 20; ++i) {
            _trader(i % 2 == 0, 5e18, r);
        }
        vol.step();
        assertEq(vol.liquidations(), 1);
        assertEq(vol.loanCount(), 0);
        assertEq(vol.lentL(), 0);
    }

    // ---------------------------------------------------------------- nothing from nothing
    // the true price stands still and nobody else trades. ANY mix of pool and venue actions can lose money
    // (fees, price impact, premium) but can never make any. gap = how far the visible oracle is off
    function testFuzz_noActionMixMakesMoney(uint256 seed, uint256 gap) public {
        gap = bound(gap, 0, 100);
        // oracle shows a stale price up to 0.5% either side of the truth, which stays at 1
        uint256 shown = (uint256(SQRT_1) * (99_750 + gap * 5)) / 100_000;
        feed.publish(uint160(shown));

        uint256 start = _equity();
        uint256 done;
        for (uint256 i; i < 60; ++i) { // many of these get refused. 40 tries sometimes left only 8 that did anything
            seed = uint256(keccak256(abi.encode(seed, i)));
            if (_act(seed % 17, seed >> 8)) ++done;
            lend.step(0);
            perp.step(0);
            vol.step();
            // the lender's real token balance always matches its books
            assertEq(t0.balanceOf(address(lend)) + lend.debt(0), 1e40 + lend.coll(0) + lend.lent(0));
            assertEq(t1.balanceOf(address(lend)) + lend.debt(1), 1e40 + lend.coll(1) + lend.lent(1));
        }
        // value everything where it stands: pull pool positions, venue debts count at the true price
        p.clear();
        assertLe(_equity(), start + 1e9, "money from nothing");
        assertGt(done, 8, "the mix barely did anything");
    }

    function _act(uint256 what, uint256 r) internal returns (bool) {
        bool z = r % 2 == 0;
        uint256 amt = bound(r >> 1, 1e12, 6e18);
        int24 lo = int24(int256(r % 40)) * 60 - 1200;
        int24 hi = lo + int24(int256((r >> 16) % 20) + 1) * 60;
        if (what == 0) try p.doSwap(z, amt * 10) { return true; } catch { return false; }
        if (what == 1) try p.doLp(lo, hi, int256(amt * 20)) { return true; } catch { return false; }
        if (what == 2) try p.clear() { return true; } catch { return false; }
        address to = address(lend);
        bytes memory d;
        if (what == 3) d = abi.encodeCall(lend.supplyCollateral, (z, amt));
        else if (what == 4) d = abi.encodeCall(lend.borrow, (z, amt));
        else if (what == 5) d = abi.encodeCall(lend.withdrawCollateral, (z, amt));
        else if (what == 6) d = abi.encodeCall(lend.repay, (z, amt));
        else if (what == 7) d = abi.encodeCall(lend.lend, (z, amt));
        else if (what == 8) d = abi.encodeCall(lend.redeem, (z, amt));
        else {
            to = what <= 11 ? address(perp) : address(vol);
            if (what == 9) d = abi.encodeCall(perp.deposit, (amt));
            else if (what == 10) d = abi.encodeCall(perp.withdraw, (amt));
            else if (what == 11) d = abi.encodeCall(perp.trade, (z ? int256(amt) : -int256(amt)));
            else if (what == 12) d = abi.encodeCall(vol.deposit, (z, amt));
            else if (what == 13) d = abi.encodeCall(vol.withdraw, (z, amt));
            else if (what <= 15) d = abi.encodeCall(vol.borrow, (lo, hi, uint128(amt * 50)));
            else d = abi.encodeCall(vol.repay, (0));
        }
        try p.exec(to, d) { return true; } catch { return false; }
    }

    function _slot0() internal view returns (uint160, int24, uint24, uint24) {
        return SlotRead.slot0(manager, key);
    }
}

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";

library SlotRead {
    function slot0(IPoolManager m, PoolKey memory k) internal view returns (uint160, int24, uint24, uint24) {
        return StateLibrary.getSlot0(m, PoolIdLibrary.toId(k));
    }
}
