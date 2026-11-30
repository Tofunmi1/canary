// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {PoolDonateTest} from "v4-core/test/PoolDonateTest.sol";
import {LabTok} from "./base/LabTok.sol";
import {LabMath} from "./base/LabMath.sol";
import {ReplayRouter} from "./base/ReplayRouter.sol";

// does a plain v4 pool, given a real day's starting state and every real trade, do what the chain did?
// pass marks are in CALIBRATION.md and were written before this first ran
contract CalibrateTest is Test {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    IPoolManager manager;
    PoolKey key;
    ReplayRouter exact;
    bool exactMode;
    PoolDonateTest donor;
    LabTok t0;
    LabTok t1;
    string j;

    struct Ev {
        uint256[] kind;
        int256[] lo;
        int256[] hi;
        int256[] dL;
        uint256[] z;
        uint256[] amountIn;
        uint256[] amountOut;
        uint256[] price;
        uint256[] liq;
        int256[] tick;
        uint256[] paid0;
        uint256[] paid1;
    }

    struct Score_ {
        uint256 swaps;
        uint256 tickOff;
        uint256 tickFar;
        uint256 liqOff; // with the tick equal
        uint256 worstPrice; // relative, WAD
        uint256 exactIn; // exact mode: swaps reproduced to the wei, by how they were asked for
        uint256 exactOut;
        uint256 limited;
    }

    function test_replayDay() public {
        string memory path = vm.envOr("LAB_REPLAY", string(""));
        if (bytes(path).length == 0) return;
        j = vm.readFile(path);
        _build();
        Score_ memory s = _replay(_load());
        _report(s);
    }

    function _u(string memory k) internal view returns (uint256) {
        return vm.parseJsonUint(j, k);
    }

    function _build() internal {
        manager = IPoolManager(deployCode("out/PoolManager.sol/PoolManager.json", abi.encode(address(this))));
        t0 = new LabTok();
        t1 = new LabTok();
        if (address(t0) > address(t1)) (t0, t1) = (t1, t0);
        key = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), 500, 10, IHooks(address(0)));
        manager.initialize(key, uint160(_u(".startPrice")));
        exact = new ReplayRouter(manager);
        exactMode = vm.envOr("LAB_EXACT", false);
        donor = new PoolDonateTest(manager);
        t0.mint(address(this), 1e60);
        t1.mint(address(this), 1e60);
        t0.mint(address(exact), 1e60);
        t1.mint(address(exact), 1e60);
        address[1] memory who = [address(donor)];
        for (uint256 i; i < 1; ++i) {
            t0.approve(who[i], type(uint256).max);
            t1.approve(who[i], type(uint256).max);
        }
        int256[] memory lo = vm.parseJsonIntArray(j, ".seed_lo");
        int256[] memory hi = vm.parseJsonIntArray(j, ".seed_hi");
        uint256[] memory L = vm.parseJsonUintArray(j, ".seed_L");
        uint256 own = _u(".seed_own");
        for (uint256 i; i < lo.length; ++i) {
            // the day's own positions get salt 0 so their burns find them, the slabs under everything salt 1
            _modify(int24(lo[i]), int24(hi[i]), int256(L[i]), i < own ? 0 : 1);
        }
        (, int24 tick,,) = manager.getSlot0(key.toId());
        assertEq(tick, int24(vm.parseJsonInt(j, ".startTick")), "start tick");
        assertEq(manager.getLiquidity(key.toId()), _u(".startLiquidity"), "start liquidity");
    }

    function _modify(int24 lo, int24 hi, int256 dL, uint256 salt) internal {
        exact.modify(key, lo, hi, dL, bytes32(salt));
    }

    function _load() internal view returns (Ev memory e) {
        e.kind = vm.parseJsonUintArray(j, ".kind");
        e.lo = vm.parseJsonIntArray(j, ".lo");
        e.hi = vm.parseJsonIntArray(j, ".hi");
        e.dL = vm.parseJsonIntArray(j, ".dL");
        e.z = vm.parseJsonUintArray(j, ".zeroForOne");
        e.amountIn = vm.parseJsonUintArray(j, ".amountIn");
        e.amountOut = vm.parseJsonUintArray(j, ".amountOut");
        e.price = vm.parseJsonUintArray(j, ".price");
        e.liq = vm.parseJsonUintArray(j, ".liq");
        e.tick = vm.parseJsonIntArray(j, ".tick");
        e.paid0 = vm.parseJsonUintArray(j, ".paid0");
        e.paid1 = vm.parseJsonUintArray(j, ".paid1");
    }

    function _replay(Ev memory e) internal returns (Score_ memory s) {
        uint256 d0 = _u(".protocolDiv0");
        uint256 d1 = _u(".protocolDiv1");
        for (uint256 i; i < e.kind.length; ++i) {
            if (e.kind[i] == 1) {
                _modify(int24(e.lo[i]), int24(e.hi[i]), e.dL[i], 0);
            } else if (e.kind[i] == 2) {
                donor.donate(key, e.paid0[i] - (d0 == 0 ? 0 : e.paid0[i] / d0), e.paid1[i] - (d1 == 0 ? 0 : e.paid1[i] / d1), "");
            } else if (e.amountIn[i] != 0) {
                _swapOne(e, i, s);
            }
        }
    }

    function _swapOne(Ev memory e, uint256 i, Score_ memory s) private {
        bool z = e.z[i] == 1;
        // blind: exact amount in, nothing taken from the log but that. the pass marks are about this one.
        // exact: look for the way of asking that reproduces price and both amounts to the wei
        if (!exactMode || !_rebuild(e, i, z, s)) _do(z, -int256(e.amountIn[i]), 0, _none());
        (uint160 p, int24 t,,) = manager.getSlot0(key.toId());
        ++s.swaps;
        uint256 want = e.price[i];
        uint256 off = (uint256(p > want ? p - want : want - p) * 1e18) / want;
        if (off > s.worstPrice) s.worstPrice = off;
        if (int256(t) != e.tick[i]) {
            ++s.tickOff;
            int256 gap = int256(t) - e.tick[i];
            if (gap > 1 || gap < -1) ++s.tickFar;
        } else if (manager.getLiquidity(key.toId()) != e.liq[i]) {
            ++s.liqOff;
        }
    }

    function _rebuild(Ev memory e, uint256 i, bool z, Score_ memory s) private returns (bool) {
        ReplayRouter.Want memory w = ReplayRouter.Want(e.amountIn[i], e.amountOut[i], uint160(e.price[i]));
        int256 in_ = -int256(e.amountIn[i]);
        if (_do(z, in_, 0, w)) {
            ++s.exactIn;
            return true;
        }
        if (e.amountOut[i] != 0 && _do(z, int256(e.amountOut[i]), 0, w)) {
            ++s.exactOut;
            return true;
        }
        // stopped by its price limit: asked for more than it used
        if (_do(z, in_ * 2 - 1000, uint160(e.price[i]), w)) {
            ++s.limited;
            return true;
        }
        return false;
    }

    function _none() private pure returns (ReplayRouter.Want memory) {}

    function _do(bool z, int256 amount, uint160 limit, ReplayRouter.Want memory w) private returns (bool) {
        if (limit == 0) limit = z ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        try exact.swap(key, IPoolManager.SwapParams(z, amount, limit), w) {
            return true;
        } catch (bytes memory why) {
            if (w.price != 0) return false; // that wasnt it
            assembly {
                revert(add(why, 32), mload(why))
            }
        }
    }

    function _err(uint256 got, uint256 want) internal pure returns (uint256) {
        if (want == 0) return got == 0 ? 0 : 1e18;
        return FullMath.mulDiv(got > want ? got - want : want - got, 1e18, want);
    }

    // growth the real pool's LPs saw = ours less the protocol's share (ours has no protocol fee)
    function _lpShare(uint256 g, uint256 div) internal pure returns (uint256) {
        return div == 0 ? g : g - g / div;
    }

    function _report(Score_ memory s) internal view {
        console2.log(
            string.concat(
                "C swaps=", vm.toString(s.swaps), " tickOff=", vm.toString(s.tickOff), " tickFar=", vm.toString(s.tickFar),
                " liqOff=", vm.toString(s.liqOff), " priceErr=", vm.toString(s.worstPrice),
                " exactIn=", vm.toString(s.exactIn), " exactOut=", vm.toString(s.exactOut),
                " limited=", vm.toString(s.limited)
            )
        );
        _fees();
        _amounts();
    }

    function _fees() internal view {
        uint256 d0 = _u(".protocolDiv0");
        uint256 d1 = _u(".protocolDiv1");
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(key.toId());
        console2.log(
            string.concat(
                "C global0=", vm.toString(_err(_lpShare(g0, d0), _u(".global0"))),
                " global1=", vm.toString(_err(_lpShare(g1, d1), _u(".global1")))
            )
        );
        int256[] memory lo = vm.parseJsonIntArray(j, ".range_lo");
        int256[] memory hi = vm.parseJsonIntArray(j, ".range_hi");
        uint256[] memory w0 = vm.parseJsonUintArray(j, ".inside0");
        uint256[] memory w1 = vm.parseJsonUintArray(j, ".inside1");
        for (uint256 i; i < lo.length; ++i) {
            (uint128 gl,) = manager.getTickLiquidity(key.toId(), int24(lo[i]));
            (uint128 gh,) = manager.getTickLiquidity(key.toId(), int24(hi[i]));
            assertGt(gl, 0, "range tick not initialised in the replay");
            assertGt(gh, 0, "range tick not initialised in the replay");
            // every tick was laid down while nothing had been earned, so inside here counts from the day's start
            (uint256 i0, uint256 i1) = manager.getFeeGrowthInside(key.toId(), int24(lo[i]), int24(hi[i]));
            console2.log(
                string.concat(
                    "C range=", vm.toString(lo[i]), ":", vm.toString(hi[i]),
                    " fee0=", vm.toString(_err(_lpShare(i0, d0), w0[i])), " fee1=", vm.toString(_err(_lpShare(i1, d1), w1[i]))
                )
            );
        }
    }

    function _amounts() internal view {
        (uint160 p,,,) = manager.getSlot0(key.toId());
        uint160 real = uint160(_u(".endPrice"));
        int256[] memory lo = vm.parseJsonIntArray(j, ".range_lo");
        int256[] memory hi = vm.parseJsonIntArray(j, ".range_hi");
        uint256 worst;
        for (uint256 i; i < lo.length; ++i) {
            (uint256 a0, uint256 a1) = LabMath.amountsAt(p, int24(lo[i]), int24(hi[i]), 1e18);
            (uint256 b0, uint256 b1) = LabMath.amountsAt(real, int24(lo[i]), int24(hi[i]), 1e18);
            if (b0 > 1e6 && _err(a0, b0) > worst) worst = _err(a0, b0);
            if (b1 > 1e6 && _err(a1, b1) > worst) worst = _err(a1, b1);
        }
        console2.log(string.concat("C amounts=", vm.toString(worst)));
    }
}
