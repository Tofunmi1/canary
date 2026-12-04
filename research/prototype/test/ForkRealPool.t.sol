// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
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
import {CanaryMath} from "../src/CanaryMath.sol";

interface IERC20 { function approve(address, uint256) external returns (bool); function balanceOf(address) external view returns (uint256); }

/// Fork of Ethereum mainnet: the REAL v4 PoolManager and the live ETH/USDC 0.05% pool (poolId 0x21c6...ca27).
contract ForkRealPoolTest is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    IPoolManager constant PM = IPoolManager(0x000000000004444c5dc75cB358380D2e3dE08A90);
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    int24 constant SP = 10;
    PoolModifyLiquidityTest lm; PoolSwapTest sw; PoolKey key; PoolId pid;

    receive() external payable {}

    function setUp() public {
        vm.createSelectFork(vm.envOr("ETH_RPC", string("https://ethereum-rpc.publicnode.com")));
        lm = new PoolModifyLiquidityTest(PM); sw = new PoolSwapTest(PM);
        key = PoolKey(Currency.wrap(address(0)), Currency.wrap(USDC), 500, SP, IHooks(address(0)));
        pid = key.toId();
        vm.deal(address(this), 2_000_000 ether);
        deal(USDC, address(this), 5e15);
        IERC20(USDC).approve(address(lm), type(uint256).max); IERC20(USDC).approve(address(sw), type(uint256).max);
    }

    // ---- helpers ----
    function _mint(int24 lo, int24 hi, int256 L, bytes32 salt) internal returns (BalanceDelta) {
        return lm.modifyLiquidity{value: 500 ether}(key, ModifyLiquidityParams(lo, hi, L, salt), "");
    }
    function _poke(int24 lo, int24 hi, bytes32 salt) internal returns (uint256 f0, uint256 f1) {
        BalanceDelta d = lm.modifyLiquidity(key, ModifyLiquidityParams(lo, hi, 0, salt), "");
        f0 = d.amount0() > 0 ? uint256(uint128(d.amount0())) : 0; f1 = d.amount1() > 0 ? uint256(uint128(d.amount1())) : 0;
    }
    function _swapEthIn(uint256 wei_) internal returns (uint256 used0) {
        BalanceDelta d = sw.swap{value: wei_}(key, SwapParams(true, -int256(wei_), TickMath.MIN_SQRT_PRICE + 1), PoolSwapTest.TestSettings(false, false), "");
        used0 = uint256(uint128(-d.amount0()));
    }
    function _swapUsdcIn(uint256 usdc) internal returns (uint256 used1) {
        BalanceDelta d = sw.swap(key, SwapParams(false, -int256(usdc), TickMath.MAX_SQRT_PRICE - 1), PoolSwapTest.TestSettings(false, false), "");
        used1 = uint256(uint128(-d.amount1()));
    }
    function _usdcFor(uint256 weiAmt) internal view returns (uint256) {
        (uint160 sp,,,) = PM.getSlot0(pid);
        return FullMath.mulDiv(FullMath.mulDiv(weiAmt, sp, 2 ** 96), sp, 2 ** 96);
    }
    function _round(int24 t) internal pure returns (int24) { return (t / SP) * SP; }

    // ---- A: the pool is real and active ----
    function test_A_pool_is_real_and_active() public view {
        (uint160 sp, int24 tick, uint24 pf, uint24 lpFee) = PM.getSlot0(pid);
        uint128 L = PM.getLiquidity(pid);
        console2.log("block", block.number); console2.log("tick", tick); console2.log("sqrtPriceX96", sp);
        console2.log("protocolFee", pf); console2.log("lpFee", lpFee); console2.log("active liquidity", L);
        assertGt(L, 0); assertEq(lpFee, 500); assertGt(sp, 0);
        console2.log("implied ETH price in USDC (raw ratio x1e12)", _usdcFor(1e18) * 1e12 / 1e18);
    }

    // ---- B: feeGrowthGlobal means fee per unit of ACTIVE liquidity, checked against the real swap engine ----
    function test_B_fee_growth_per_liquidity_equals_charged_fee_over_active_liquidity() public {
        // a full-range LP that never matters for the check, just so our own swaps have depth if the book is thin
        uint256 checked; uint256 worstRelPpb; uint256 seed = 4242;
        for (uint256 k; k < 40; k++) {
            seed = uint256(keccak256(abi.encode(seed, k)));
            bool ethIn = (seed & 1) == 0;
            uint256 amtEth = bound(seed >> 8, 1e16, 3e17); // 0.01 - 0.3 ETH: small, usually inside one tick
            uint128 Lb = PM.getLiquidity(pid);
            (uint256 g0a, uint256 g1a) = PM.getFeeGrowthGlobals(pid);
            uint256 used = ethIn ? _swapEthIn(amtEth) : _swapUsdcIn(_usdcFor(amtEth));
            uint128 La = PM.getLiquidity(pid);
            (uint256 g0b, uint256 g1b) = PM.getFeeGrowthGlobals(pid);
            if (La != Lb) continue; // crossed a liquidity-changing tick: single-step identity does not apply
            uint256 dg = ethIn ? g0b - g0a : g1b - g1a;
            uint256 got = FullMath.mulDiv(dg, Lb, 2 ** 128); // fee credited to the pool's active liquidity
            uint256 want = used * 500 / 1e6;                // fee charged = input * lpFee
            uint256 d = got > want ? got - want : want - got;
            assertLe(d, want / 1e6 + 2, "fee per active liquidity");
            if (want > 0) { uint256 rel = d * 1e9 / want; if (rel > worstRelPpb) worstRelPpb = rel; }
            checked++;
        }
        console2.log("single-step swaps checked (no liquidity change)", checked); console2.log("worst relative gap (ppb)", worstRelPpb);
        assertGe(checked, 10);
    }

    // ---- C: twin identities on the real pool: full range, wide range, narrow range, mixed swaps crossing real ticks ----
    function test_C_twin_identities_on_real_pool() public {
        (, int24 tick0,,) = PM.getSlot0(pid);
        int24 fLo = TickMath.minUsableTick(SP); int24 fHi = TickMath.maxUsableTick(SP);
        int24 wLo = _round(tick0 - 400); int24 wHi = _round(tick0 + 400); // about +-4%
        int24 nLo = _round(tick0 - 40);  int24 nHi = _round(tick0 + 40);  // about +-0.4%
        uint128 LF = 1e15; uint128 LW = 2e15; uint128 LN = 3e15;
        _mint(fLo, fHi, int256(uint256(LF)), bytes32(uint256(1)));
        _mint(wLo, wHi, int256(uint256(LW)), bytes32(uint256(2)));
        _mint(nLo, nHi, int256(uint256(LN)), bytes32(uint256(3)));
        (uint256 g0a, uint256 g1a) = PM.getFeeGrowthGlobals(pid);
        (uint256 w0a, uint256 w1a) = PM.getFeeGrowthInside(pid, wLo, wHi);
        (uint256 n0a, uint256 n1a) = PM.getFeeGrowthInside(pid, nLo, nHi);
        uint256 seed = 99; int24 minT = tick0; int24 maxT = tick0;
        for (uint256 k; k < 30; k++) {
            seed = uint256(keccak256(abi.encode(seed, k)));
            uint256 amtEth = bound(seed >> 8, 5e17, 60e18); // 0.5 - 60 ETH: large enough to leave the narrow range and cross real ticks
            if ((seed & 1) == 0) _swapEthIn(amtEth); else _swapUsdcIn(_usdcFor(amtEth));
            (, int24 t,,) = PM.getSlot0(pid); if (t < minT) minT = t; if (t > maxT) maxT = t;
        }
        console2.log("tick visited min", int256(minT)); console2.log("tick visited max", int256(maxT));
        (uint256 g0b, uint256 g1b) = PM.getFeeGrowthGlobals(pid);
        (uint256 w0b, uint256 w1b) = PM.getFeeGrowthInside(pid, wLo, wHi);
        (uint256 n0b, uint256 n1b) = PM.getFeeGrowthInside(pid, nLo, nHi);
        (uint256 ff0, uint256 ff1) = _poke(fLo, fHi, bytes32(uint256(1)));
        (uint256 fw0, uint256 fw1) = _poke(wLo, wHi, bytes32(uint256(2)));
        (uint256 fn0, uint256 fn1) = _poke(nLo, nHi, bytes32(uint256(3)));
        assertApproxEqAbs(ff0, CanaryMath.feeOwed(LF, g0b, g0a), 1); assertApproxEqAbs(ff1, CanaryMath.feeOwed(LF, g1b, g1a), 1);
        assertApproxEqAbs(fw0, CanaryMath.feeOwed(LW, w0b, w0a), 1); assertApproxEqAbs(fw1, CanaryMath.feeOwed(LW, w1b, w1a), 1);
        assertApproxEqAbs(fn0, CanaryMath.feeOwed(LN, n0b, n0a), 1); assertApproxEqAbs(fn1, CanaryMath.feeOwed(LN, n1b, n1a), 1);
        console2.log("full-range fees (token0 wei, token1 raw)", ff0, ff1);
        console2.log("narrow-range fees", fn0, fn1);
        assertGt(ff0 + ff1, 0);
    }

    // ---- D: V_R against what the real pool actually returns on withdrawal, in range and out of range ----
    function _vrCase(int24 halfWidth, uint256 swapEth, bool ethIn) internal {
        (, int24 t0,,) = PM.getSlot0(pid);
        int24 lo = _round(t0 - halfWidth); int24 hi = _round(t0 + halfWidth); uint128 L = 4e15;
        uint256 id = vm.snapshotState();
        _mint(lo, hi, int256(uint256(L)), bytes32(uint256(7)));
        if (ethIn) _swapEthIn(swapEth); else _swapUsdcIn(_usdcFor(swapEth));
        _poke(lo, hi, bytes32(uint256(7))); // collect fees first so the burn returns principal only
        (uint160 sp,,,) = PM.getSlot0(pid);
        BalanceDelta d = _mint(lo, hi, -int256(uint256(L)), bytes32(uint256(7)));
        uint256 a0 = uint256(uint128(d.amount0())); uint256 a1 = uint256(uint128(d.amount1()));
        (uint256 x, uint256 y) = CanaryMath.holdings(L, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), sp);
        assertApproxEqAbs(x, a0, 2, "x vs real withdrawal"); assertApproxEqAbs(y, a1, 2, "y vs real withdrawal");
        uint256 vReal = FullMath.mulDiv(FullMath.mulDiv(a0, sp, 2 ** 96), sp, 2 ** 96) + a1;
        uint256 vLib = CanaryMath.valueAtR(L, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), sp);
        assertApproxEqAbs(vLib, vReal, 4 + vReal / 1e9);
        (, int24 t1,,) = PM.getSlot0(pid);
        console2.log("case tick before", int256(t0)); console2.log("case tick after", int256(t1)); console2.log(t1 >= lo && t1 < hi);
        vm.revertToState(id);
    }
    function test_D_VR_vs_real_withdrawal() public {
        _vrCase(300, 2e18, true);     // wide range, small swap: stays in range
        _vrCase(300, 2e18, false);
        _vrCase(20, 60e18, true);     // narrow range, large swap: expected to leave the range downward
        _vrCase(20, 60e18, false);    // ... and upward
    }

    // ---- E: what the hook's reads would cost ----
    function test_E_gas_of_reads() public view {
        uint256 g = gasleft(); PM.getFeeGrowthGlobals(pid); uint256 g1 = g - gasleft();
        g = gasleft(); PM.getFeeGrowthInside(pid, -2000, 2000); uint256 g2 = g - gasleft();
        g = gasleft(); PM.getSlot0(pid); uint256 g3 = g - gasleft();
        g = gasleft(); CanaryMath.valueAtR(4e15, TickMath.getSqrtPriceAtTick(-300), TickMath.getSqrtPriceAtTick(300), TickMath.getSqrtPriceAtTick(0)); uint256 g4 = g - gasleft();
        console2.log("gas: getFeeGrowthGlobals", g1); console2.log("gas: getFeeGrowthInside", g2);
        console2.log("gas: getSlot0", g3); console2.log("gas: valueAtR", g4);
    }
}
