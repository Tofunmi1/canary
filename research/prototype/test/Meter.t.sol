// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test, console2} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {PoolModifyLiquidityTest} from "v4-core/test/PoolModifyLiquidityTest.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {TransientSlots} from "../src/lib/TransientSlots.sol";
import {PassageClock} from "../src/lib/PassageClock.sol";
import {BucketFeeMeter} from "../src/lib/BucketFeeMeter.sol";
import {CanaryMeterHook} from "../src/CanaryMeterHook.sol";
import {CanaryMeter} from "../src/CanaryMeter.sol";

// ====================================================================== harnesses
contract TransientHarness {
    function cache(uint160 s, int24 t, bool zf, uint256 g, uint128 l) external {
        TransientSlots.cacheSwapStart(s, t, zf, g, l);
    }

    function take() external returns (bool, uint160, int24, bool, uint256, uint128) {
        return TransientSlots.takeSwapStart();
    }

    function guarded(bool reenter) external {
        TransientSlots.enter();
        if (reenter) this.guarded(false);
        TransientSlots.exit();
    }

    function accAdd(bytes32 k, int256 d) external returns (int256) {
        return TransientSlots.accAdd(k, d);
    }

    function accGet(bytes32 k) external view returns (int256) {
        return TransientSlots.accGet(k);
    }

    function accTake(bytes32 k) external returns (int256) {
        return TransientSlots.accTake(k);
    }
}

contract ClockHarness {
    bytes32 constant SLOT = keccak256("test.clock");

    function observe(int24 t, uint24 h) external returns (uint256 n) {
        (n,,) = PassageClock.observe(SLOT, t, h);
    }

    function read() external view returns (PassageClock.View memory) {
        return PassageClock.read(SLOT);
    }
}

contract MeterHarness {
    bytes32 constant BASE = keccak256("test.meter");
    uint256 public immutable n;
    bool public immutable fenwick;
    bool public immutable sums;

    constructor(uint256 _n, bool _fenwick, bool _sums) {
        n = _n;
        fenwick = _fenwick;
        sums = _sums;
    }

    function add(uint256 b, uint256 g0, uint256 g1) external {
        if (fenwick) BucketFeeMeter.fenwickAdd(BASE, n, b, g0, g1);
        else BucketFeeMeter.blockedAdd(BASE, n, b, g0, g1, sums);
    }

    function range(uint256 lo, uint256 hi) external view returns (uint256, uint256) {
        return fenwick ? BucketFeeMeter.fenwickRange(BASE, lo, hi) : BucketFeeMeter.blockedRange(BASE, n, lo, hi, sums);
    }
}

/// Plain-Solidity reference of PassageClock (same rules, no packing, no assembly).
contract ClockRef {
    bool public init;
    int24 public ref;
    int24 public pend;
    uint256 public pb;
    uint64 public passages;
    uint32 public reversals;
    uint32 public events;
    uint8 public lastDir;
    uint256 public sqrtSum;

    function observe(int24 t, uint256 blk, uint24 h) external {
        if (!init) {
            init = true;
            ref = t;
            pend = t;
            pb = blk;
            return;
        }
        if (pb != blk) {
            int256 d = int256(pend) - int256(ref);
            uint256 ad = d < 0 ? uint256(-d) : uint256(d);
            uint256 k = ad / h;
            if (k > 0) {
                int256 nr = d > 0 ? int256(ref) + int256(k * h) : int256(ref) - int256(k * h);
                uint8 dir = d > 0 ? 1 : 2;
                if (lastDir != 0 && lastDir != dir) reversals++;
                passages += uint64(k);
                events++;
                lastDir = dir;
                int256 m = (int256(ref) + nr) / 2;
                if (m < TickMath.MIN_TICK) m = TickMath.MIN_TICK;
                if (m > TickMath.MAX_TICK) m = TickMath.MAX_TICK;
                sqrtSum += k * uint256(TickMath.getSqrtPriceAtTick(int24(m)));
                ref = int24(nr);
                pend = t;
                pb = blk;
                return;
            }
        }
        // nothing counted: the pending tick only changes if the tick did (same state either way, see PassageClock)
        if (t != pend) {
            pend = t;
            pb = blk;
        }
    }
}

// ====================================================================== library tests
contract TransientSlotsTest is Test {
    TransientHarness h;

    function setUp() public {
        h = new TransientHarness();
    }

    function testFuzz_swapStart_roundtrip_and_clears(uint160 s, int24 t, bool zf, uint256 g, uint128 l) public {
        h.cache(s, t, zf, g, l);
        (bool ok, uint160 s2, int24 t2, bool zf2, uint256 g2, uint128 l2) = h.take();
        assertTrue(ok);
        assertEq(s2, s);
        assertEq(t2, t);
        assertEq(zf2, zf);
        assertEq(g2, g);
        assertEq(l2, l);
        // consumed: a second swap in the same transaction must not see the old value
        (ok, s2, t2, zf2, g2, l2) = h.take();
        assertFalse(ok);
        assertEq(s2, 0);
        assertEq(g2, 0);
        assertEq(l2, 0);
    }

    function test_lock_blocks_reentry_and_releases() public {
        vm.expectRevert(TransientSlots.Reentered.selector);
        h.guarded(true);
        h.guarded(false); // released after a clean exit
        h.guarded(false);
    }

    function testFuzz_accumulators(bytes32 a, bytes32 b, int128 x, int128 y) public {
        vm.assume(a != b);
        h.accAdd(a, x);
        h.accAdd(a, y);
        h.accAdd(b, y);
        assertEq(h.accGet(a), int256(x) + int256(y));
        assertEq(h.accGet(b), int256(y));
        assertEq(h.accTake(a), int256(x) + int256(y));
        assertEq(h.accGet(a), 0);
    }
}

contract PassageClockTest is Test {
    ClockHarness c;
    ClockRef r;
    uint256 BN = 1000; // own block counter: via-ir may cache block.number reads in the test contract

    function setUp() public {
        c = new ClockHarness();
        r = new ClockRef();
        vm.roll(BN);
    }

    function _obs(int24 t, uint24 h) internal {
        c.observe(t, h);
        r.observe(t, BN, h);
    }

    function _same() internal view {
        PassageClock.View memory v = c.read();
        assertEq(v.initialised, r.init(), "init");
        assertEq(v.refTick, r.ref(), "ref");
        assertEq(v.pendingTick, r.pend(), "pend");
        assertEq(uint256(v.pendingBlock), r.pb() & 0xffffffffff, "pb");
        assertEq(v.passages, r.passages(), "passages");
        assertEq(v.reversals, r.reversals(), "reversals");
        assertEq(v.events, r.events(), "events");
        assertEq(v.lastDir, r.lastDir(), "lastDir");
        assertEq(v.sqrtSum, r.sqrtSum(), "sqrtSum");
    }

    function testFuzz_matches_reference(uint256 seed, uint24 h, int24 start) public {
        h = uint24(bound(h, 1, 3000));
        int256 t = bound(start, TickMath.MIN_TICK, TickMath.MAX_TICK);
        for (uint256 i; i < 120; ++i) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            // mostly small moves, sometimes jumps, clamped to the tick range
            int256 step = int256(seed % 4001) - 2000;
            if (seed % 13 == 0) step *= 50;
            t += step;
            if (t < TickMath.MIN_TICK) t = TickMath.MIN_TICK;
            if (t > TickMath.MAX_TICK) t = TickMath.MAX_TICK;
            if ((seed >> 64) % 2 == 0) {
                BN += 1 + (seed >> 128) % 3;
                vm.roll(BN);
            }
            _obs(int24(t), h);
        }
        _same();
    }

    function test_push_and_revert_inside_one_block_does_not_count() public {
        _obs(0, 10);
        BN++;
        vm.roll(BN);
        _obs(500, 10); // pushed 50 passages away ...
        _obs(0, 10); // ... and back in the same block
        BN++;
        vm.roll(BN);
        _obs(1, 10);
        assertEq(c.read().passages, 0, "a move that did not survive its block is not a passage");
        _same();
    }

    function test_persisted_move_counts_once_as_one_event() public {
        _obs(0, 10);
        BN++;
        vm.roll(BN);
        _obs(55, 10); // persisted to block end
        BN++;
        vm.roll(BN);
        _obs(55, 10); // first swap of the next block counts it
        PassageClock.View memory v = c.read();
        assertEq(v.passages, 5);
        assertEq(v.events, 1);
        assertEq(v.refTick, 50);
        _same();
    }

    function test_extreme_ticks_never_revert() public {
        _obs(TickMath.MAX_TICK, 3000);
        BN++;
        vm.roll(BN);
        _obs(TickMath.MIN_TICK, 3000);
        BN++;
        vm.roll(BN);
        _obs(TickMath.MAX_TICK, 3000);
        BN++;
        vm.roll(BN);
        _obs(TickMath.MAX_TICK, 3000);
        _same();
        assertGt(c.read().passages, 0);
    }
}

contract BucketFeeMeterTest is Test {
    uint256 constant M128 = type(uint128).max;

    function _run(bool fenwick, bool sums, uint256 seed) internal {
        uint256 n = 256;
        MeterHarness m = new MeterHarness(n, fenwick, sums);
        uint256[] memory r0 = new uint256[](n);
        uint256[] memory r1 = new uint256[](n);
        for (uint256 i; i < 60; ++i) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            uint256 b = seed % n;
            uint256 g0 = (seed >> 8) % 3 == 0 ? type(uint256).max - seed : seed >> 100; // includes values above 2^128
            uint256 g1 = uint256(keccak256(abi.encode(seed)));
            m.add(b, g0, g1);
            unchecked {
                r0[b] = (r0[b] + (g0 & M128)) & M128;
                r1[b] = (r1[b] + (g1 & M128)) & M128;
            }
        }
        for (uint256 q; q < 40; ++q) {
            seed = uint256(keccak256(abi.encode(seed, "q", q)));
            uint256 lo = seed % n;
            uint256 hi = lo + (seed >> 32) % (n - lo);
            uint256 e0;
            uint256 e1;
            unchecked {
                for (uint256 b = lo; b <= hi; ++b) {
                    e0 = (e0 + r0[b]) & M128;
                    e1 = (e1 + r1[b]) & M128;
                }
            }
            (uint256 a0, uint256 a1) = m.range(lo, hi);
            assertEq(a0, e0, "lane 0");
            assertEq(a1, e1, "lane 1");
        }
    }

    function testFuzz_fenwick_matches_naive(uint256 seed) public {
        _run(true, false, seed);
    }

    function test_blocked_head_loop_repro() public {
        MeterHarness m = new MeterHarness(256, false, true);
        m.add(0, 1000, 0); // outside the queried range
        m.add(2, 7, 0);
        m.add(130, 5, 0);
        (uint256 a0,) = m.range(2, 200); // starts off a block boundary and spans whole blocks
        assertEq(a0, 12);
    }

    function testFuzz_blocked_matches_naive(uint256 seed) public {
        _run(false, true, seed);
    }

    function testFuzz_blocked_without_sums_matches_naive(uint256 seed) public {
        _run(false, false, seed);
    }
}

// ====================================================================== against a real PoolManager
abstract contract MeterHookBase is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    IPoolManager manager;
    PoolSwapTest sw;
    PoolModifyLiquidityTest lm;
    MockERC20 t0;
    MockERC20 t1;
    CanaryMeterHook hook;
    PoolKey key;
    PoolId pid;
    PoolKey plain; // same pool without the hook, for gas overhead
    int24 constant SP = 60;
    int24 constant W = 60;
    uint256 constant NB = 512; // 60-tick buckets: the grid spans ticks -15360 .. +15360
    uint256 BN = 100;

    function fenwickLayout() internal pure virtual returns (bool);
    function blockSumsOn() internal pure virtual returns (bool);
    function capacityOn() internal pure virtual returns (bool);

    function _deployHook(address hookAddr) internal virtual {
        deployCodeTo(
            "CanaryMeterHook.sol:CanaryMeterHook",
            abi.encode(manager, W, NB, uint24(10), fenwickLayout(), blockSumsOn(), capacityOn()),
            hookAddr
        );
    }

    function _label() internal pure virtual returns (string memory) {
        if (fenwickLayout()) return "fenwick";
        if (blockSumsOn()) return "blocked+sums";
        return capacityOn() ? "blocked+capacity" : "lean";
    }

    function setUp() public {
        vm.roll(BN);
        // PoolManager pins solc 0.8.26, so deploy it from its artifact instead of importing it into this 0.8.38 file
        manager = IPoolManager(deployCode("out/PoolManager.sol/PoolManager.json", abi.encode(address(this))));
        sw = new PoolSwapTest(manager);
        lm = new PoolModifyLiquidityTest(manager);
        MockERC20 a = new MockERC20("A", "A", 18);
        MockERC20 b = new MockERC20("B", "B", 18);
        (t0, t1) = address(a) < address(b) ? (a, b) : (b, a);
        t0.mint(address(this), 1e36);
        t1.mint(address(this), 1e36);
        t0.approve(address(sw), type(uint256).max);
        t1.approve(address(sw), type(uint256).max);
        t0.approve(address(lm), type(uint256).max);
        t1.approve(address(lm), type(uint256).max);
        address hookAddr = address(
            uint160(Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG) ^ (uint160(0x4444) << 144)
        );
        _deployHook(hookAddr);
        hook = CanaryMeterHook(hookAddr);
        key = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), 3000, SP, IHooks(hookAddr));
        plain = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), 3000, SP, IHooks(address(0)));
        pid = key.toId();
        manager.initialize(key, uint160(1 << 96));
        manager.initialize(plain, uint160(1 << 96));
        for (uint256 i; i < 2; ++i) {
            PoolKey memory k = i == 0 ? key : plain;
            lm.modifyLiquidity(k, ModifyLiquidityParams(-6000, 6000, 1e24, 0), "");
            lm.modifyLiquidity(k, ModifyLiquidityParams(-600, 600, 3e24, 0), "");
            lm.modifyLiquidity(k, ModifyLiquidityParams(0, 60, 5e24, 0), "");
        }
    }

    function _swap(PoolKey memory k, bool zf, uint256 amt) internal {
        // a swap further past the price limit reverts inside v4 itself; skip it, it is not what these tests measure
        (uint160 sp,,,) = manager.getSlot0(k.toId());
        if (zf ? sp <= TickMath.MIN_SQRT_PRICE + 1 : sp >= TickMath.MAX_SQRT_PRICE - 1) return;
        BN++;
        vm.roll(BN);
        sw.swap(
            k,
            SwapParams(zf, -int256(amt), zf ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
    }

    function _v4Inside(int24 lo, int24 hi) internal view returns (uint256 g0, uint256 g1) {
        (uint256 a, uint256 b) = manager.getFeeGrowthInside(pid, lo, hi);
        return (a >> 32, b >> 32);
    }

    function _meter(int24 lo, int24 hi) internal view returns (uint256, uint256) {
        return hook.growthInTicks(pid, lo, hi);
    }

    function _relClose(uint256 a, uint256 b, uint256 absTol) internal pure {
        uint256 d = a > b ? a - b : b - a;
        uint256 rel = (a > b ? a : b) / 1e9; // 1e-9 relative
        assertLe(d, absTol + rel, "meter vs v4");
    }

    function test_single_bucket_swaps_match_v4_exactly() public {
        _swap(key, false, 1.35e22); // move off the bucket edge at tick 0 to about tick 30
        assertEq(hook.bucketOf(pid, _tick()), NB / 2, "inside the centre bucket");
        (uint256 v0a, uint256 v1a) = _v4Inside(0, 60);
        (uint256 m0a, uint256 m1a) = _meter(0, 60);
        for (uint256 i; i < 12; ++i) _swap(key, i % 2 == 0, 1e18 + i * 1e17);
        (uint256 v0b, uint256 v1b) = _v4Inside(0, 60);
        (uint256 m0b, uint256 m1b) = _meter(0, 60);
        assertEq(hook.bucketOf(pid, _tick()), NB / 2, "price stayed in the centre bucket");
        // one floor per swap is the only difference
        assertApproxEqAbs(m0b - m0a, v0b - v0a, 12);
        assertApproxEqAbs(m1b - m1a, v1b - v1a, 12);
        assertGt(m0b - m0a, 0);
        assertGt(m1b - m1a, 0);
    }

    /// both ends inside liquidity: the split must match v4's own per-range accounting
    function test_crossing_swaps_inside_liquidity_match_v4() public {
        (uint256 v0a, uint256 v1a) = _v4Inside(-600, 600);
        (uint256 m0a, uint256 m1a) = _meter(-600, 600);
        uint256 k;
        for (uint256 i; i < 10; ++i) {
            _swap(key, true, 2.5e23 + i * 5e21); // down past -600, staying above -6000
            _swap(key, false, 3e23 + i * 5e21); // back up past +600, staying below +6000
            k += 2;
        }
        (, int24 t,,) = manager.getSlot0(pid);
        assertTrue(t > -6000 && t < 6000, "never left the liquid region");
        (uint256 v0b, uint256 v1b) = _v4Inside(-600, 600);
        (uint256 m0b, uint256 m1b) = _meter(-600, 600);
        _relClose(m0b - m0a, v0b - v0a, k);
        _relClose(m1b - m1a, v1b - v1a, k);
        console2.log("passages after crossing swaps", hook.clock(pid).passages);
    }

    /// starts in liquidity and runs out of it: fill from the start must still match v4
    function test_swap_that_runs_out_of_liquidity_matches_v4() public {
        (uint256 v0a,) = _v4Inside(-600, 600);
        (uint256 m0a,) = _meter(-600, 600);
        (uint256 w0a,) = _v4Inside(-6000, -600);
        (uint256 n0a,) = _meter(-6000, -600);
        _swap(key, true, 1e30); // to the price limit, far past the last liquidity at -6000
        (uint256 v0b,) = _v4Inside(-600, 600);
        (uint256 m0b,) = _meter(-600, 600);
        (uint256 w0b,) = _v4Inside(-6000, -600);
        (uint256 n0b,) = _meter(-6000, -600);
        _relClose(m0b - m0a, v0b - v0a, 1);
        _relClose(n0b - n0a, w0b - w0a, 1);
    }

    /// starts in an empty region and comes back into liquidity: fill from the end must match v4
    function test_swap_that_comes_back_into_liquidity_matches_v4() public {
        _swap(key, true, 1e30); // park the price at the bottom limit, outside all liquidity
        (uint256 v1a, uint256 x) = (0, 0);
        (x, v1a) = _v4Inside(-600, 600);
        (uint256 m0, uint256 m1a) = _meter(-600, 600);
        m0;
        _swap(key, false, 6e23); // back up into the liquid region, ending inside it
        (, int24 t,,) = manager.getSlot0(pid);
        assertTrue(t > -6000 && t < 6000, "ended inside liquidity");
        (, uint256 v1b) = _v4Inside(-600, 600);
        (, uint256 m1b) = _meter(-600, 600);
        _relClose(m1b - m1a, v1b - v1a, 1);
    }

    /// limit to limit through the only liquidity (an island, zero liquidity at both ends): exact per range too
    struct Totals {
        uint256 g0;
        uint256 g1;
        uint256 t0;
        uint256 t1;
    }

    function _totals() internal view returns (Totals memory t) {
        (t.g0, t.g1) = manager.getFeeGrowthGlobals(pid);
        (t.t0, t.t1) = hook.growthInBuckets(pid, 0, NB - 1);
    }

    /// the whole grid holds exactly the pool's global growth since `a` (one floor per swap)
    function _assertTotals(Totals memory a, uint256 swaps) internal view {
        Totals memory b = _totals();
        assertApproxEqAbs(b.t0 - a.t0, (b.g0 - a.g0) >> 32, swaps);
        assertApproxEqAbs(b.t1 - a.t1, (b.g1 - a.g1) >> 32, swaps);
    }

    function test_island_swap_matches_v4() public {
        Totals memory t = _totals();
        _swap(key, true, 1e30); // park at the bottom limit
        (uint256 v0a, uint256 v1a) = _v4Inside(-600, 600);
        (uint256 m0a, uint256 m1a) = _meter(-600, 600);
        _swap(key, false, 1e30); // from the bottom limit to the top limit, through the island
        _swap(key, true, 1e30); // and back down
        (uint256 v0b, uint256 v1b) = _v4Inside(-600, 600);
        (uint256 m0b, uint256 m1b) = _meter(-600, 600);
        _relClose(m0b - m0a, v0b - v0a, 2);
        _relClose(m1b - m1a, v1b - v1a, 2);
        _assertTotals(t, 3);
    }

    /// liquidity at both ends but an empty stretch in between (a hole inside the path): exact
    function test_hole_inside_the_path_matches_v4() public {
        lm.modifyLiquidity(key, ModifyLiquidityParams(-12000, -9000, 2e24, 0), ""); // island below an empty gap
        (uint256 a0,) = _v4Inside(-12000, -9000);
        (uint256 b0,) = _v4Inside(-600, 600);
        (uint256 ma,) = _meter(-12000, -9000);
        (uint256 mb,) = _meter(-600, 600);
        _swap(key, true, 6e23); // from tick 0 down through -6000, across the empty -9000..-6000 gap, into the island
        (, int24 t,,) = manager.getSlot0(pid);
        assertTrue(t > -12000 && t < -9000, "ended inside the lower island");
        (uint256 a1,) = _v4Inside(-12000, -9000);
        (uint256 b1,) = _v4Inside(-600, 600);
        (uint256 na,) = _meter(-12000, -9000);
        (uint256 nb,) = _meter(-600, 600);
        _relClose(na - ma, a1 - a0, 1);
        _relClose(nb - mb, b1 - b0, 1);
        (uint256 gap,) = _meter(-9000, -6000);
        assertEq(gap, 0, "no fees in the empty gap");
    }

    /// the meter uses v4's exact growth, which is already net of the protocol fee: no special case needed
    function test_protocol_fee_pool_matches_v4() public {
        manager.setProtocolFeeController(address(this));
        manager.setProtocolFee(key, (uint24(400) << 12) | 400); // 400 pips each direction
        (,, uint24 pf,) = manager.getSlot0(pid);
        assertGt(pf, 0, "protocol fee on");
        (uint256 v0a, uint256 v1a) = _v4Inside(-600, 600);
        (uint256 m0a, uint256 m1a) = _meter(-600, 600);
        for (uint256 i; i < 6; ++i) {
            _swap(key, true, 2.5e23);
            _swap(key, false, 3e23);
        }
        (uint256 v0b, uint256 v1b) = _v4Inside(-600, 600);
        (uint256 m0b, uint256 m1b) = _meter(-600, 600);
        _relClose(m0b - m0a, v0b - v0a, 12);
        _relClose(m1b - m1a, v1b - v1a, 12);
    }

    /// capacity layer, constant liquidity: C must be the sum of exact growth / L over the swaps
    function test_capacity_single_bucket_is_growth_over_liquidity() public {
        if (!capacityOn()) return;
        _swap(key, false, 1.35e22); // into the middle of the centre bucket
        (uint256 c0a, uint256 c1a) = hook.capacityInTicks(pid, 0, 60);
        uint256 e0;
        uint256 e1;
        for (uint256 i; i < 6; ++i) {
            (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(pid);
            uint128 L = manager.getLiquidity(pid);
            _swap(key, i % 2 == 0, 1e18);
            (uint256 h0, uint256 h1) = manager.getFeeGrowthGlobals(pid);
            e0 += FullMath.mulDiv((h0 - g0) >> 32, 1 << 64, L);
            e1 += FullMath.mulDiv((h1 - g1) >> 32, 1 << 64, L);
        }
        (uint256 c0b, uint256 c1b) = hook.capacityInTicks(pid, 0, 60);
        assertEq(c0b - c0a, e0);
        assertEq(c1b - c1a, e1);
        assertGt(e0, 0);
    }

    /// capacity layer across a liquidity change: C = sum over regions of (v4 inside growth) / (region liquidity)
    function test_capacity_across_liquidity_change_matches_v4_regions() public {
        if (!capacityOn()) return;
        _swap(key, false, 1.35e22); // to about tick 30, inside [0, 60) where L = 1e24 + 3e24 + 5e24
        (uint256 hiA,) = _v4Inside(0, 60);
        (uint256 loA,) = _v4Inside(-600, 0);
        (uint256 cA,) = hook.capacityInTicks(pid, -600, 60);
        _swap(key, true, 1e23); // down to about -493, where L = 1e24 + 3e24
        (uint256 hiB,) = _v4Inside(0, 60);
        (uint256 loB,) = _v4Inside(-600, 0);
        (uint256 cB,) = hook.capacityInTicks(pid, -600, 60);
        // _v4Inside is already shifted to the meter's X96
        uint256 expected = FullMath.mulDiv(hiB - hiA, 1 << 64, 9e24) + FullMath.mulDiv(loB - loA, 1 << 64, 4e24);
        _relClose(cB - cA, expected, 4);
        assertGt(cB - cA, 0);
    }

    function test_one_crossing_swap_matches_v4_exactly() public {
        (uint256 v0a,) = _v4Inside(-600, 600);
        (uint256 m0a,) = _meter(-600, 600);
        (uint256 g0a,) = manager.getFeeGrowthGlobals(pid);
        _swap(key, true, 1e23); // from tick 0 down to about -493: crosses about 9 buckets
        (uint256 v0b,) = _v4Inside(-600, 600);
        (uint256 m0b,) = _meter(-600, 600);
        (uint256 g0b,) = manager.getFeeGrowthGlobals(pid);
        (uint256 all0,) = hook.growthInBuckets(pid, 0, NB - 1);
        assertEq(m0b - m0a, v0b - v0a, "range growth equals v4's feeGrowthInside");
        assertEq(all0, (g0b - g0a) >> 32, "grid total equals v4's feeGrowthGlobal");
    }

    function testFuzz_meter_tracks_v4(uint256 seed) public {
        (uint256 v0a, uint256 v1a) = _v4Inside(-600, 600);
        (uint256 m0a, uint256 m1a) = _meter(-600, 600);
        uint256 k = 8;
        for (uint256 i; i < k; ++i) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            _swap(key, seed % 2 == 0, bound(seed >> 8, 1e15, 5e22)); // 8 * 5e22 cannot leave the liquid region
        }
        (uint256 v0b, uint256 v1b) = _v4Inside(-600, 600);
        (uint256 m0b, uint256 m1b) = _meter(-600, 600);
        _relClose(m0b - m0a, v0b - v0a, k);
        _relClose(m1b - m1a, v1b - v1a, k);
    }

    function test_clock_counts_block_end_ticks() public {
        ClockRef r = new ClockRef();
        for (uint256 i; i < 16; ++i) {
            _swap(key, i % 3 != 0, 2e23);
            (, int24 t,,) = manager.getSlot0(pid);
            r.observe(t, BN, 10);
        }
        PassageClock.View memory v = hook.clock(pid);
        assertEq(v.passages, r.passages());
        assertEq(v.events, r.events());
        assertEq(v.reversals, r.reversals());
        assertEq(v.sqrtSum, r.sqrtSum());
        assertGt(v.passages, 0);
    }

    function test_swap_to_price_limit_never_reverts() public {
        // drain the pool to the bottom of the price range and back: the meter and clock must not brick swaps
        _swap(key, true, 1e30);
        (, int24 t,,) = manager.getSlot0(pid);
        assertLt(t, -6000);
        _swap(key, false, 1e30);
        _swap(key, false, 1e30);
        _swap(key, true, 1e30);
    }

    function _gasOf(PoolKey memory k, bool zf, uint256 amt) internal returns (uint256 g) {
        g = gasleft();
        _swap(k, zf, amt);
        g -= gasleft();
    }

    function test_gas_overhead() public {
        string memory lay = _label();
        // both pools: move to the middle of the centre bucket, then touch the buckets the measured swaps will use
        _swap(key, false, 1.35e22);
        _swap(plain, false, 1.35e22);
        uint256 first = _gasOf(key, true, 1e18) - _gasOf(plain, true, 1e18);
        console2.log(lay, "first swap after the move (fresh slots)", first);
        for (uint256 i; i < 4; ++i) {
            _swap(key, i % 2 == 0, 1e18);
            _swap(plain, i % 2 == 0, 1e18);
        }
        uint256 steady = _gasOf(key, false, 1e18) - _gasOf(plain, false, 1e18);
        console2.log(lay, "steady single-bucket swap overhead", steady);
        console2.log(lay, "plain swap (no hook), same size", _gasOf(plain, true, 1e18));
        // a typical crossing: about 9 buckets down and back (first pass writes fresh slots, second is steady)
        _swap(key, true, 1e23);
        _swap(plain, true, 1e23);
        _swap(key, false, 1.1e23);
        _swap(plain, false, 1.1e23);
        uint256 cross = _gasOf(key, true, 1e23) - _gasOf(plain, true, 1e23);
        console2.log(lay, "steady 9-bucket crossing swap overhead", cross);
        console2.log(lay, "plain 9-bucket crossing swap (no hook)", _gasOf(plain, false, 1e23));
    }

    /// worst cases the swapper pays for: limit to limit through all liquidity, and a swap that runs out of it
    function test_gas_worst_case() public {
        string memory lay = _label();
        uint256 a = _gasOf(key, true, 1e30) - _gasOf(plain, true, 1e30);
        console2.log(lay, "worst case: run out of liquidity to the bottom limit", a);
        uint256 b = _gasOf(key, false, 1e30) - _gasOf(plain, false, 1e30);
        console2.log(lay, "worst case: bottom limit to top limit through the island", b);
    }

    function _tick() internal view returns (int24 t) {
        (, t,,) = manager.getSlot0(pid);
    }
}

/// blocked layout, no block sums, capacity layer on (the full feature set)
contract MeterHookBlockedTest is MeterHookBase {
    function fenwickLayout() internal pure override returns (bool) {
        return false;
    }

    function blockSumsOn() internal pure override returns (bool) {
        return false;
    }

    function capacityOn() internal pure override returns (bool) {
        return true;
    }
}

/// blocked layout with block sums, no capacity layer
contract MeterHookBlockedSumsTest is MeterHookBase {
    function fenwickLayout() internal pure override returns (bool) {
        return false;
    }

    function blockSumsOn() internal pure override returns (bool) {
        return true;
    }

    function capacityOn() internal pure override returns (bool) {
        return false;
    }
}

contract MeterHookFenwickTest is MeterHookBase {
    function fenwickLayout() internal pure override returns (bool) {
        return true;
    }

    function blockSumsOn() internal pure override returns (bool) {
        return false;
    }

    function capacityOn() internal pure override returns (bool) {
        return false;
    }
}

/// the lean meter (no block sums, no capacity layer): the cheapest swap path
contract MeterHookLeanTest is MeterHookBase {
    function fenwickLayout() internal pure override returns (bool) {
        return false;
    }

    function blockSumsOn() internal pure override returns (bool) {
        return false;
    }

    function capacityOn() internal pure override returns (bool) {
        return false;
    }
}

// ====================================================================== the module: only the pool's own hook drives it
contract CanaryMeterModuleTest is Test {
    using PoolIdLibrary for PoolKey;

    IPoolManager manager;
    CanaryMeter meter;
    PoolKey key;

    function setUp() public {
        manager = IPoolManager(deployCode("out/PoolManager.sol/PoolManager.json", abi.encode(address(this))));
        meter = new CanaryMeter(manager, 60, 512, 10, false, false, false);
        MockERC20 a = new MockERC20("A", "A", 18);
        MockERC20 b = new MockERC20("B", "B", 18);
        (address x, address y) = address(a) < address(b) ? (address(a), address(b)) : (address(b), address(a));
        key = PoolKey(Currency.wrap(x), Currency.wrap(y), 3000, 60, IHooks(address(0)));
        manager.initialize(key, uint160(1 << 96));
    }

    function test_only_the_pool_hook_can_register() public {
        vm.expectRevert(CanaryMeter.NotPoolHook.selector);
        meter.init(key); // msg.sender is not address(key.hooks)
    }

    function test_strangers_cannot_record_into_a_pool() public {
        vm.expectRevert(CanaryMeter.NotPoolHook.selector);
        meter.record(key, uint160(1 << 96), 0, true, 0, 1);
    }

    function test_a_caller_can_only_reach_pools_it_is_the_hook_of() public {
        // naming itself as the hook gives a different pool id: the real pool's meter is untouched
        PoolKey memory mine = key;
        mine.hooks = IHooks(address(this));
        meter.record(mine, uint160(1 << 96), 0, true, 1 << 200, 1); // unregistered pool: ignored, never reverts
        (uint256 g0, uint256 g1) = meter.growthInBuckets(key.toId(), 0, 511);
        assertEq(g0 + g1, 0);
        assertFalse(PoolId.unwrap(mine.toId()) == PoolId.unwrap(key.toId()));
    }

    function test_unknown_pool_cannot_register() public {
        PoolKey memory k = key;
        k.fee = 500; // never initialised
        k.hooks = IHooks(address(this));
        vm.expectRevert(CanaryMeter.PoolNotInitialised.selector);
        meter.init(k);
    }
}

/// research baseline: the lean meter in plain Solidity, swap-start cache in `transient` variables
contract MeterHookPlainTransientTest is MeterHookLeanTest {
    function _deployHook(address hookAddr) internal override {
        deployCodeTo("CanaryMeterHookPlain.sol:CanaryMeterHookPlain", abi.encode(manager, W, NB, uint24(10), true), hookAddr);
    }

    function _label() internal pure override returns (string memory) {
        return "plain+transient";
    }
}

/// research baseline: the lean meter in plain Solidity, swap-start cache in ordinary storage (pre-EIP-1153)
contract MeterHookPlainStorageTest is MeterHookLeanTest {
    function _deployHook(address hookAddr) internal override {
        deployCodeTo("CanaryMeterHookPlain.sol:CanaryMeterHookPlain", abi.encode(manager, W, NB, uint24(10), false), hookAddr);
    }

    function _label() internal pure override returns (string memory) {
        return "plain+storage";
    }
}
