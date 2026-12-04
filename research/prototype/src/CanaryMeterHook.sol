// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/types/BeforeSwapDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/types/PoolOperation.sol";
import {PassageClock} from "./lib/PassageClock.sol";
import {BucketFeeMeter} from "./lib/BucketFeeMeter.sol";
import {MeterCore} from "./lib/MeterCore.sol";

/// @title CanaryMeterHook
/// @notice The pool-native measurement layer of Canary as a pool's own hook: a per-bucket fee meter (with an optional
/// capacity layer) and a passage (tick-time) clock for every pool that uses it. It holds no funds and changes no swap.
/// CanaryMeter is the same logic as a module, for a hook that does more (CanaryHook).
///
/// Swap path: beforeSwap tstores the start state; afterSwap records the exact fee growth into buckets and ticks the clock.
/// The meter only measures; it never reverts a swap (walks are bounded, arithmetic wraps or is checked safe).
contract CanaryMeterHook is IHooks {
    using PoolIdLibrary for PoolKey;
    using BucketFeeMeter for BucketFeeMeter.Grid;

    IPoolManager public immutable manager;
    int24 public immutable width;         // ticks per bucket
    uint256 public immutable buckets;     // grid size
    uint24 public immutable passageTicks; // h
    bool public immutable fenwick;        // meter layout
    bool public immutable blockSums;      // blocked layout: keep block sums (faster range reads, one more write per swap)
    bool public immutable capacity;       // keep the capacity layer (one more write per swap)

    error NotManager();
    error NotImplemented();

    constructor(
        IPoolManager _manager,
        int24 _width,
        uint256 _buckets,
        uint24 _passageTicks,
        bool _fenwick,
        bool _blockSums,
        bool _capacity
    ) {
        require(_width > 0 && _buckets > 1 && _passageTicks > 0, "params");
        require(!_fenwick || (_buckets & (_buckets - 1)) == 0, "fenwick needs 2^k buckets");
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 w = uint256(int256(_width)); // _width > 0 checked above
        // the grid never needs to span more than the whole tick range; this also keeps the origin inside int24
        require(_buckets * w <= 2 * 887272 + w, "grid wider than tick range");
        manager = _manager;
        width = _width;
        buckets = _buckets;
        passageTicks = _passageTicks;
        fenwick = _fenwick;
        blockSums = _blockSums;
        capacity = _capacity;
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

    // ------------------------------------------------------------------ grid
    function _grid(PoolId id, int24 spacing, int24 origin) internal view returns (BucketFeeMeter.Grid memory) {
        return BucketFeeMeter.Grid({
            manager: manager,
            id: id,
            spacing: spacing,
            base: MeterCore.slot(id, MeterCore.METER_NS),
            capBase: MeterCore.slot(id, MeterCore.CAP_NS),
            origin: origin,
            width: width,
            n: buckets,
            fenwick: fenwick,
            sums: blockSums,
            capacity: capacity
        });
    }

    /// @notice Grid of a pool for readouts (spacing only matters on the swap path, so it is 0 here).
    function grid(PoolId id) public view returns (BucketFeeMeter.Grid memory) {
        return _grid(id, 0, MeterCore.loadOrigin(MeterCore.slot(id, MeterCore.CLOCK_NS)));
    }

    // ------------------------------------------------------------------ hooks
    function afterInitialize(address, PoolKey calldata key, uint160, int24 tick) external onlyManager returns (bytes4) {
        MeterCore.storeOrigin(MeterCore.slot(key.toId(), MeterCore.CLOCK_NS), MeterCore.originFor(tick, width, buckets));
        return IHooks.afterInitialize.selector;
    }

    function beforeSwap(address, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        external
        onlyManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        MeterCore.start(manager, key.toId(), params.zeroForOne);
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function afterSwap(address, PoolKey calldata key, SwapParams calldata, BalanceDelta, bytes calldata)
        external
        onlyManager
        returns (bytes4, int128)
    {
        PoolId id = key.toId();
        bytes32 clockSlot = MeterCore.slot(id, MeterCore.CLOCK_NS);
        // one cold read: the origin lives in the clock word, which observe() then reads warm
        MeterCore.finish(_grid(id, key.tickSpacing, MeterCore.loadOrigin(clockSlot)), clockSlot, passageTicks);
        return (IHooks.afterSwap.selector, 0);
    }

    // ------------------------------------------------------------------ readouts
    /// @notice Fee growth per unit liquidity (X96, both tokens) accumulated in buckets [lo, hi] so far.
    /// Fees a position of liquidity L in those buckets would have earned between two reads = L * difference / 2^96.
    function growthInBuckets(PoolId id, uint256 lo, uint256 hi) external view returns (uint256 g0X96, uint256 g1X96) {
        return grid(id).range(lo, hi);
    }

    /// @notice Same, addressed by ticks: all buckets overlapping [tickLower, tickUpper).
    function growthInTicks(PoolId id, int24 tickLower, int24 tickUpper) external view returns (uint256, uint256) {
        BucketFeeMeter.Grid memory g = grid(id);
        return g.range(g.bucketOf(tickLower), g.bucketOf(tickUpper - 1));
    }

    /// @notice Capacity layer over [tickLower, tickUpper): an extra position of size l would have earned about
    /// l * dG / 2^96 - l^2 * dC / 2^160 between two reads (dG from growthInTicks, dC from this).
    function capacityInTicks(PoolId id, int24 tickLower, int24 tickUpper) external view returns (uint256, uint256) {
        BucketFeeMeter.Grid memory g = grid(id);
        return g.capacityRange(g.bucketOf(tickLower), g.bucketOf(tickUpper - 1));
    }

    function bucketOf(PoolId id, int24 tick) external view returns (uint256) {
        return grid(id).bucketOf(tick);
    }

    /// @notice True if [tickLower, tickUpper) is a whole number of buckets inside the grid (its readout is exact).
    function aligned(PoolId id, int24 tickLower, int24 tickUpper) external view returns (bool) {
        return grid(id).aligned(tickLower, tickUpper);
    }

    function clock(PoolId id) external view returns (PassageClock.View memory) {
        return PassageClock.read(MeterCore.slot(id, MeterCore.CLOCK_NS));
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
