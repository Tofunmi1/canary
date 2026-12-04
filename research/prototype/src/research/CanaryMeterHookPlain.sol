// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/types/BeforeSwapDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/types/PoolOperation.sol";
import {PassageClock} from "../lib/PassageClock.sol"; // only for the View struct, so readouts have the same ABI
import {BucketFeeMeterPlain} from "./BucketFeeMeterPlain.sol";

/// @title CanaryMeterHookPlain (research: gas baseline)
/// @notice Same design as the lean CanaryMeterHook (blocked layout, no block sums, no capacity layer, same walk, same
/// clock rules including the skipped write), written in plain Solidity with no inline assembly:
///   - swap-start cache: `transient` state variables (0.8.28+), or ordinary storage written then cleared when
///     `transientCache` is false (what a hook had to do before EIP-1153);
///   - clock: one struct the compiler packs into a single slot, loaded to memory and written back in one assignment;
///   - meter: mapping of a packed two-lane struct (BucketFeeMeterPlain).
/// Same readout ABI as CanaryMeterHook, so the same tests run against it.
contract CanaryMeterHookPlain is IHooks {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    IPoolManager public immutable manager;
    int24 public immutable width;
    uint256 public immutable buckets;
    uint24 public immutable passageTicks;
    bool public immutable transientCache;

    // 24 + 24 + 40 + 64 + 32 + 32 + 8 + 8 + 24 = 256 bits: one slot
    struct Clock {
        int24 ref;
        int24 pend;
        uint40 pb;
        uint64 passages;
        uint32 reversals;
        uint32 events;
        uint8 lastDir;
        bool init;
        int24 origin;
    }

    mapping(PoolId => Clock) internal clocks;
    mapping(PoolId => uint256) internal sqrtSums;
    mapping(PoolId => mapping(uint256 => BucketFeeMeterPlain.Lanes)) internal meter;

    // swap-start cache, transient (packed by the compiler into one transient slot plus two)
    uint160 transient tSqrt;
    int24 transient tTick;
    bool transient tZf;
    bool transient tSet;
    uint256 transient tGrowth;
    uint128 transient tLiq;

    // the same cache in ordinary storage (pre-EIP-1153 baseline)
    uint160 sSqrt;
    int24 sTick;
    bool sZf;
    bool sSet;
    uint256 sGrowth;
    uint128 sLiq;

    error NotManager();
    error NotImplemented();

    constructor(IPoolManager _manager, int24 _width, uint256 _buckets, uint24 _passageTicks, bool _transientCache) {
        manager = _manager;
        width = _width;
        buckets = _buckets;
        passageTicks = _passageTicks;
        transientCache = _transientCache;
        Hooks.validateHookPermissions(this, getHookPermissions());
    }

    function getHookPermissions() public pure returns (Hooks.Permissions memory p) {
        p.afterInitialize = true;
        p.beforeSwap = true;
        p.afterSwap = true;
    }

    modifier onlyManager() {
        if (msg.sender != address(manager)) revert NotManager();
        _;
    }

    function _grid(PoolId id, int24 spacing, int24 origin) internal view returns (BucketFeeMeterPlain.Grid memory) {
        return BucketFeeMeterPlain.Grid({
            manager: manager, id: id, spacing: spacing, origin: origin, width: width, n: buckets
        });
    }

    // ------------------------------------------------------------------ hooks
    function afterInitialize(address, PoolKey calldata key, uint160, int24 tick) external onlyManager returns (bytes4) {
        int256 w = int256(width);
        int256 t = int256(tick);
        // forge-lint: disable-next-line(divide-before-multiply)
        int256 floorT = t >= 0 ? (t / w) * w : -(((-t) + w - 1) / w) * w;
        // forge-lint: disable-next-line(unsafe-typecast)
        clocks[key.toId()].origin = int24(floorT - int256(buckets / 2) * w);
        return IHooks.afterInitialize.selector;
    }

    function beforeSwap(address, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        external
        onlyManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        PoolId id = key.toId();
        (uint160 sp, int24 tick,,) = manager.getSlot0(id);
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(id);
        uint128 liq = manager.getLiquidity(id);
        if (transientCache) {
            tSqrt = sp;
            tTick = tick;
            tZf = params.zeroForOne;
            tSet = true;
            tGrowth = params.zeroForOne ? g0 : g1;
            tLiq = liq;
        } else {
            sSqrt = sp;
            sTick = tick;
            sZf = params.zeroForOne;
            sSet = true;
            sGrowth = params.zeroForOne ? g0 : g1;
            sLiq = liq;
        }
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function afterSwap(address, PoolKey calldata key, SwapParams calldata, BalanceDelta, bytes calldata)
        external
        onlyManager
        returns (bytes4, int128)
    {
        BucketFeeMeterPlain.Swap memory sw;
        uint256 growA;
        bool ok;
        if (transientCache) {
            (ok, sw.sA, sw.tA, sw.zeroForOne, growA, sw.liqStart) = (tSet, tSqrt, tTick, tZf, tGrowth, tLiq);
            (tSet, tSqrt, tTick, tZf, tGrowth, tLiq) = (false, 0, 0, false, 0, 0);
        } else {
            (ok, sw.sA, sw.tA, sw.zeroForOne, growA, sw.liqStart) = (sSet, sSqrt, sTick, sZf, sGrowth, sLiq);
            (sSet, sSqrt, sTick, sZf, sGrowth, sLiq) = (false, 0, 0, false, 0, 0);
        }
        if (ok) _record(key, sw, growA);
        return (IHooks.afterSwap.selector, 0);
    }

    function _record(PoolKey calldata key, BucketFeeMeterPlain.Swap memory sw, uint256 growA) internal {
        PoolId id = key.toId();
        (sw.sB, sw.tB,,) = manager.getSlot0(id);
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(id);
        unchecked {
            sw.exactX96 = ((sw.zeroForOne ? g0 : g1) - growA) >> 32;
        }
        Clock memory c = clocks[id];
        BucketFeeMeterPlain.recordSwap(meter[id], _grid(id, key.tickSpacing, c.origin), sw, 128, 512);
        _observe(id, c, sw.tB);
    }

    /// @dev PassageClock.observe in plain Solidity: same rules, same skipped write.
    function _observe(PoolId id, Clock memory c, int24 tick) internal {
        // forge-lint: disable-next-line(unsafe-typecast)
        uint40 blk = uint40(block.number);
        if (!c.init) {
            c.init = true;
            c.ref = tick;
            c.pend = tick;
            c.pb = blk;
            clocks[id] = c;
            return;
        }
        uint256 n;
        int24 oldRef = c.ref;
        if (c.pb != blk) {
            int256 d = int256(c.pend) - int256(c.ref);
            // forge-lint: disable-next-line(unsafe-typecast)
            uint256 ad = d < 0 ? uint256(-d) : uint256(d); // sign handled: both casts are of non-negative values
            n = ad / passageTicks;
            if (n != 0) {
                // forge-lint: disable-next-line(unsafe-typecast)
                int256 step = int256(n * passageTicks); // n * h <= |d| < 2^25
                // forge-lint: disable-next-line(unsafe-typecast)
                c.ref = int24(d > 0 ? int256(oldRef) + step : int256(oldRef) - step);
                uint8 dir = d > 0 ? 1 : 2;
                unchecked {
                    if (c.lastDir != 0 && c.lastDir != dir) ++c.reversals;
                    // forge-lint: disable-next-line(unsafe-typecast)
                    c.passages += uint64(n);
                    ++c.events;
                }
                c.lastDir = dir;
            }
        }
        if (n == 0 && c.pend == tick) return;
        c.pend = tick;
        c.pb = blk;
        clocks[id] = c;
        if (n != 0) {
            int256 m = (int256(oldRef) + int256(c.ref)) / 2;
            if (m < TickMath.MIN_TICK) m = TickMath.MIN_TICK;
            if (m > TickMath.MAX_TICK) m = TickMath.MAX_TICK;
            // forge-lint: disable-next-line(unsafe-typecast)
            sqrtSums[id] += n * uint256(TickMath.getSqrtPriceAtTick(int24(m)));
        }
    }

    // ------------------------------------------------------------------ readouts (same ABI as CanaryMeterHook)
    function growthInBuckets(PoolId id, uint256 lo, uint256 hi) external view returns (uint256, uint256) {
        return BucketFeeMeterPlain.range(meter[id], lo, hi);
    }

    function growthInTicks(PoolId id, int24 tickLower, int24 tickUpper) external view returns (uint256, uint256) {
        BucketFeeMeterPlain.Grid memory g = _grid(id, 0, clocks[id].origin);
        return BucketFeeMeterPlain.range(
            meter[id], BucketFeeMeterPlain.bucketOf(g, tickLower), BucketFeeMeterPlain.bucketOf(g, tickUpper - 1)
        );
    }

    function capacityInTicks(PoolId, int24, int24) external pure returns (uint256, uint256) {
        return (0, 0); // the plain baseline is the lean meter: no capacity layer
    }

    function bucketOf(PoolId id, int24 tick) external view returns (uint256) {
        return BucketFeeMeterPlain.bucketOf(_grid(id, 0, clocks[id].origin), tick);
    }

    function clock(PoolId id) external view returns (PassageClock.View memory v) {
        Clock memory c = clocks[id];
        v = PassageClock.View({
            initialised: c.init,
            refTick: c.ref,
            pendingTick: c.pend,
            pendingBlock: c.pb,
            passages: c.passages,
            reversals: c.reversals,
            events: c.events,
            lastDir: c.lastDir,
            sqrtSum: sqrtSums[id]
        });
    }

    // ------------------------------------------------------------------ unused callbacks
    function beforeInitialize(address, PoolKey calldata, uint160) external pure returns (bytes4) {
        revert NotImplemented();
    }

    function beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        external
        pure
        returns (bytes4)
    {
        revert NotImplemented();
    }

    function afterAddLiquidity(
        address,
        PoolKey calldata,
        ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert NotImplemented();
    }

    function beforeRemoveLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        external
        pure
        returns (bytes4)
    {
        revert NotImplemented();
    }

    function afterRemoveLiquidity(
        address,
        PoolKey calldata,
        ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert NotImplemented();
    }

    function beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        revert NotImplemented();
    }

    function afterDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        revert NotImplemented();
    }
}
