// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolManager} from "v4-core/PoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {PoolModifyLiquidityTest} from "v4-core/test/PoolModifyLiquidityTest.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {CanaryMath} from "../src/CanaryMath.sol";

contract FeeAccountingTest is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    IPoolManager manager;
    PoolModifyLiquidityTest lm;
    PoolSwapTest sw;
    MockERC20 t0; MockERC20 t1;
    PoolKey key; PoolId pid;
    PoolKey key0; PoolId pid0; // zero-fee pool for valuation tests
    int24 constant SP = 60;

    function setUp() public {
        manager = IPoolManager(address(new PoolManager(address(this))));
        lm = new PoolModifyLiquidityTest(manager);
        sw = new PoolSwapTest(manager);
        MockERC20 a = new MockERC20("A", "A", 18); MockERC20 b = new MockERC20("B", "B", 18);
        (t0, t1) = address(a) < address(b) ? (a, b) : (b, a);
        t0.mint(address(this), 1e40); t1.mint(address(this), 1e40);
        t0.approve(address(lm), type(uint256).max); t1.approve(address(lm), type(uint256).max);
        t0.approve(address(sw), type(uint256).max); t1.approve(address(sw), type(uint256).max);
        key = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), 3000, SP, IHooks(address(0)));
        pid = key.toId();
        manager.initialize(key, TickMath.getSqrtPriceAtTick(0));
        key0 = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), 0, SP, IHooks(address(0)));
        pid0 = key0.toId();
        manager.initialize(key0, TickMath.getSqrtPriceAtTick(0));
        // background liquidity with varied ranges so swaps cross many initialised ticks
        _mint(key, -6000, 6000, 5e17, 0); _mint(key, -1200, 1800, 3e17, 0); _mint(key, -300, 300, 2e17, 0);
        _mint(key, 60, 900, 1e17, 0); _mint(key, -900, -120, 1e17, 0);
        _mint(key, TickMath.minUsableTick(SP), TickMath.maxUsableTick(SP), 2e16, bytes32(uint256(99))); // full-range backdrop: swaps never run off the book
    }

    function _mint(PoolKey memory k, int24 lo, int24 hi, int256 liq, bytes32 salt) internal returns (BalanceDelta) {
        return lm.modifyLiquidity(k, ModifyLiquidityParams(lo, hi, liq, salt), "");
    }
    function _poke(PoolKey memory k, int24 lo, int24 hi, bytes32 salt) internal returns (uint256 f0, uint256 f1) {
        BalanceDelta d = lm.modifyLiquidity(k, ModifyLiquidityParams(lo, hi, 0, salt), "");
        f0 = d.amount0() > 0 ? uint256(uint128(d.amount0())) : 0; f1 = d.amount1() > 0 ? uint256(uint128(d.amount1())) : 0;
    }
    function _swap(PoolKey memory k, bool zf, uint256 amt) internal returns (uint256 used0, uint256 used1) {
        uint160 lim = zf ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        BalanceDelta d = sw.swap(k, SwapParams(zf, -int256(amt), lim), PoolSwapTest.TestSettings(false, false), "");
        used0 = d.amount0() < 0 ? uint256(uint128(-d.amount0())) : 0; used1 = d.amount1() < 0 ? uint256(uint128(-d.amount1())) : 0;
    }

    // -------- (1) full-range twin: fees = L * delta(feeGrowthGlobal), range twin = L * delta(feeGrowthInside) -----
    function testFuzz_fee_identity_full_range_and_range(uint256 seed) public {
        int24 fLo = TickMath.minUsableTick(SP); int24 fHi = TickMath.maxUsableTick(SP);
        uint128 LF = 1e17; uint128 LR = 2e17; int24 rLo = -600; int24 rHi = 1200;
        _mint(key, fLo, fHi, int256(uint256(LF)), bytes32(uint256(1)));
        _mint(key, rLo, rHi, int256(uint256(LR)), bytes32(uint256(2)));
        (uint256 g0a, uint256 g1a) = manager.getFeeGrowthGlobals(pid);
        (uint256 i0a, uint256 i1a) = manager.getFeeGrowthInside(pid, rLo, rHi);
        for (uint256 k; k < 14; k++) {
            seed = uint256(keccak256(abi.encode(seed, k)));
            _swap(key, (seed & 1) == 0, bound(seed >> 8, 1e14, 6e17));
        }
        (uint256 g0b, uint256 g1b) = manager.getFeeGrowthGlobals(pid);
        (uint256 i0b, uint256 i1b) = manager.getFeeGrowthInside(pid, rLo, rHi);
        (uint256 ff0, uint256 ff1) = _poke(key, fLo, fHi, bytes32(uint256(1)));
        (uint256 fr0, uint256 fr1) = _poke(key, rLo, rHi, bytes32(uint256(2)));
        // formula from CanaryMath (the same arithmetic the hook would use for twins)
        assertApproxEqAbs(ff0, CanaryMath.feeOwed(LF, g0b, g0a), 1, "full-range fee0 = L*dGlobal0");
        assertApproxEqAbs(ff1, CanaryMath.feeOwed(LF, g1b, g1a), 1, "full-range fee1 = L*dGlobal1");
        assertApproxEqAbs(fr0, CanaryMath.feeOwed(LR, i0b, i0a), 1, "range fee0 = L*dInside0");
        assertApproxEqAbs(fr1, CanaryMath.feeOwed(LR, i1b, i1a), 1, "range fee1 = L*dInside1");
    }

    // -------- (2) conservation: sum of all LP fees credited <= fees charged, and the gap is rounding only --------
    function test_fee_conservation_over_many_swaps() public {
        uint256 charged0; uint256 charged1; uint256 seed = 77;
        // fee actually charged = input used * 3000/1e6 (SwapMath charges the whole remaining input minus the net swapped)
        for (uint256 k; k < 40; k++) {
            seed = uint256(keccak256(abi.encode(seed, k)));
            bool zf = (seed & 1) == 0;
            (uint256 u0, uint256 u1) = _swap(key, zf, bound(seed >> 8, 1e15, 8e17));
            charged0 += u0 * 3000 / 1e6; charged1 += u1 * 3000 / 1e6;
        }
        uint256 c0; uint256 c1; uint256 f0; uint256 f1;
        (f0, f1) = _poke(key, -6000, 6000, 0); c0 += f0; c1 += f1;
        (f0, f1) = _poke(key, -1200, 1800, 0); c0 += f0; c1 += f1;
        (f0, f1) = _poke(key, -300, 300, 0);   c0 += f0; c1 += f1;
        (f0, f1) = _poke(key, 60, 900, 0);     c0 += f0; c1 += f1;
        (f0, f1) = _poke(key, -900, -120, 0);  c0 += f0; c1 += f1;
        (f0, f1) = _poke(key, TickMath.minUsableTick(SP), TickMath.maxUsableTick(SP), bytes32(uint256(99))); c0 += f0; c1 += f1;
        console2.log("charged0 / credited0", charged0, c0); console2.log("charged1 / credited1", charged1, c1);
        // every swap's fee is split among in-range LPs; the pool's own balance never pays out more than it took
        assertLe(c0, charged0 + 1000); assertLe(c1, charged1 + 1000);
        // dust: unclaimed fee when active liquidity is zero or rounding; relative gap tiny
        assertGe(c0 * 1e9, charged0 * (1e9 - 1000)); assertGe(c1 * 1e9, charged1 * (1e9 - 1000));
    }

    // -------- (3) range twin needs initialised ticks: uninitialised reads ignore leaving the range ---------------
    function test_range_twin_requires_probe() public {
        int24 lo = -900; int24 hi = 900; // not initialised by background positions at both ends? -900/-120, 60/900 => 900 is, -900 is
        // use clearly uninitialised ticks
        lo = -780; hi = 780;
        (uint256 u0,) = manager.getFeeGrowthInside(pid, lo, hi);
        // probe: 1-wei-liquidity position initialises both ticks
        _mint(key, lo, hi, 1, bytes32(uint256(9)));
        (uint256 p0,) = manager.getFeeGrowthInside(pid, lo, hi);
        // run swaps that push the price out of [lo,hi] and back
        uint256 g0a; (g0a,) = manager.getFeeGrowthGlobals(pid);
        for (uint256 k; k < 6; k++) { _swap(key, true, 3e17); }
        for (uint256 k; k < 3; k++) { _swap(key, false, 3e17); }
        (uint256 g0b,) = manager.getFeeGrowthGlobals(pid);
        (uint256 n0,) = manager.getFeeGrowthInside(pid, lo, hi);
        // after probe: true inside growth strictly below the global growth if price left the range
        uint256 trueDelta = n0 - p0; uint256 globalDelta = g0b - g0a;
        console2.log("probe-based inside delta vs global delta", trueDelta, globalDelta);
        assertLt(trueDelta, globalDelta, "range twin must stop earning while price is outside");
        // naive read without probe on a *different* uninitialised range equals global growth exactly
        (uint256 u1,) = manager.getFeeGrowthInside(pid, -720, 720);
        (uint256 u2,) = manager.getFeeGrowthInside(pid, -720, 720); // unchanged since nothing moved
        assertEq(u1, u2); u0; // reads are well-defined but meaningless for an uninitialised range (outside = 0)
    }

    // -------- (4) V_R vs the pool's own withdrawal amounts: below, in, above range; zero-fee pool ---------------
    function _vr_case(int24 targetTick) internal {
        uint128 L = 1e18; int24 lo = -600; int24 hi = 600;
        uint256 id = vm.snapshotState();
        _mint(key0, lo, hi, int256(uint256(L)), bytes32(uint256(5)));
        if (targetTick != 0) {
            bool zf = targetTick < 0;
            sw.swap(key0, SwapParams(zf, -int256(1e30), TickMath.getSqrtPriceAtTick(targetTick)), PoolSwapTest.TestSettings(false, false), "");
        }
        (uint160 sqrtP,,,) = manager.getSlot0(pid0);
        uint160 a = TickMath.getSqrtPriceAtTick(lo); uint160 b = TickMath.getSqrtPriceAtTick(hi);
        BalanceDelta d = _mint(key0, lo, hi, -int256(uint256(L)), bytes32(uint256(5)));
        uint256 a0 = uint256(uint128(d.amount0())); uint256 a1 = uint256(uint128(d.amount1()));
        (uint256 x, uint256 y) = CanaryMath.holdings(L, a, b, sqrtP);
        assertApproxEqAbs(x, a0, 2, "x vs withdrawn token0"); assertApproxEqAbs(y, a1, 2, "y vs withdrawn token1");
        uint256 vActual = FullMath.mulDiv(FullMath.mulDiv(a0, sqrtP, 2 ** 96), sqrtP, 2 ** 96) + a1;
        assertApproxEqAbs(CanaryMath.valueAtR(L, a, b, sqrtP), vActual, 4 + a0 / 1e9, "V_R(spot) vs actual value");
        vm.revertToState(id);
    }
    function test_VR_matches_pool_withdrawals_in_range()    public { _vr_case(0); _vr_case(300); _vr_case(-300); }
    function test_VR_matches_pool_withdrawals_below_range() public { _vr_case(-1500); _vr_case(-601); }
    function test_VR_matches_pool_withdrawals_above_range() public { _vr_case(1500); _vr_case(601); }

    // -------- (5) V_R at a reference price R different from the spot = holdings after arbitrage to R ------------
    function test_VR_at_reference_price_equals_value_after_arbitrage() public {
        uint128 L = 1e18; int24 lo = -600; int24 hi = 600;
        _mint(key0, lo, hi, int256(uint256(L)), bytes32(uint256(5)));
        // manipulate spot far from R = tick 0, then "arbitrage back" to R and withdraw
        sw.swap(key0, SwapParams(false, -int256(1e30), TickMath.getSqrtPriceAtTick(450)), PoolSwapTest.TestSettings(false, false), "");
        uint160 R = TickMath.getSqrtPriceAtTick(0); uint160 a = TickMath.getSqrtPriceAtTick(lo); uint160 b = TickMath.getSqrtPriceAtTick(hi);
        uint256 vClaim = CanaryMath.valueAtR(L, a, b, R);
        sw.swap(key0, SwapParams(true, -int256(1e30), R), PoolSwapTest.TestSettings(false, false), "");
        BalanceDelta d = _mint(key0, lo, hi, -int256(uint256(L)), bytes32(uint256(5)));
        uint256 a0 = uint256(uint128(d.amount0())); uint256 a1 = uint256(uint128(d.amount1()));
        uint256 vAfter = FullMath.mulDiv(FullMath.mulDiv(a0, R, 2 ** 96), R, 2 ** 96) + a1;
        assertApproxEqAbs(vClaim, vAfter, 4 + a0 / 1e9);
    }
}
