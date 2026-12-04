// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {PassageClock} from "./lib/PassageClock.sol";
import {BucketFeeMeter} from "./lib/BucketFeeMeter.sol";
import {MeterCore} from "./lib/MeterCore.sol";
import {ICanaryMeter, Pos} from "./interfaces/ICanaryMeter.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {CanaryMath} from "./CanaryMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

/// @title CanaryMeter
/// @notice The Canary meter as a module: same swap-path logic as CanaryMeterHook (MeterCore), driven by another hook.
/// The hook caches the start state in its own transient storage in beforeSwap and passes it to record() from afterSwap,
/// so a swap costs one call into the module. Used by CanaryHook, which is too close to the 24,576-byte limit to inline
/// the meter. One deployment serves many hooks with no access-control storage: record() only accepts
/// msg.sender == address(key.hooks), and the hook is part of the pool id, so a caller can only write its own pools.
contract CanaryMeter is ICanaryMeter {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using BucketFeeMeter for BucketFeeMeter.Grid;

    IPoolManager public immutable manager;
    int24 public immutable width;
    uint256 public immutable buckets;
    uint24 public immutable passageTicks;
    bool public immutable fenwick;
    bool public immutable blockSums;
    bool public immutable capacity;

    error NotPoolHook();
    error AlreadyRegistered();
    error PoolNotInitialised();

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
        require(_buckets * w <= 2 * 887272 + w, "grid wider than tick range");
        manager = _manager;
        width = _width;
        buckets = _buckets;
        passageTicks = _passageTicks;
        fenwick = _fenwick;
        blockSums = _blockSums;
        capacity = _capacity;
    }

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

    // ------------------------------------------------------------------ driven by the pool's hook
    function init(PoolKey calldata key) external {
        if (msg.sender != address(key.hooks)) revert NotPoolHook();
        PoolId id = key.toId();
        bytes32 clockSlot = MeterCore.slot(id, MeterCore.CLOCK_NS);
        if (MeterCore.isRegistered(clockSlot)) revert AlreadyRegistered();
        (uint160 sp, int24 tick,,) = manager.getSlot0(id);
        if (sp == 0) revert PoolNotInitialised();
        MeterCore.storeOrigin(clockSlot, MeterCore.originFor(tick, width, buckets));
    }

    function record(
        PoolKey calldata key,
        uint160 sqrtPriceStartX96,
        int24 tickStart,
        bool zeroForOne,
        uint256 growthStartX128,
        uint128 liquidityStart
    ) external {
        if (msg.sender != address(key.hooks)) revert NotPoolHook();
        PoolId id = key.toId();
        bytes32 clockSlot = MeterCore.slot(id, MeterCore.CLOCK_NS);
        if (!MeterCore.isRegistered(clockSlot)) return; // never block a swap
        BucketFeeMeter.Swap memory sw;
        sw.sA = sqrtPriceStartX96;
        sw.tA = tickStart;
        sw.zeroForOne = zeroForOne;
        sw.liqStart = liquidityStart;
        MeterCore.finishFrom(
            _grid(id, key.tickSpacing, MeterCore.loadOrigin(clockSlot)), clockSlot, passageTicks, sw, growthStartX128
        );
    }

    // ------------------------------------------------------------------ readouts
    function growthInBuckets(PoolId id, uint256 lo, uint256 hi) external view returns (uint256, uint256) {
        return grid(id).range(lo, hi);
    }

    function growthInTicks(PoolId id, int24 tickLower, int24 tickUpper) external view returns (uint256, uint256) {
        BucketFeeMeter.Grid memory g = grid(id);
        return g.range(g.bucketOf(tickLower), g.bucketOf(tickUpper - 1));
    }

    function capacityInTicks(PoolId id, int24 tickLower, int24 tickUpper) external view returns (uint256, uint256) {
        BucketFeeMeter.Grid memory g = grid(id);
        return g.capacityRange(g.bucketOf(tickLower), g.bucketOf(tickUpper - 1));
    }

    function bucketOf(PoolId id, int24 tick) external view returns (uint256) {
        return grid(id).bucketOf(tick);
    }

    function aligned(PoolId id, int24 tickLower, int24 tickUpper) external view returns (bool) {
        return grid(id).aligned(tickLower, tickUpper);
    }

    function clock(PoolId id) external view returns (PassageClock.View memory) {
        return PassageClock.read(MeterCore.slot(id, MeterCore.CLOCK_NS));
    }

    /// @inheritdoc ICanaryMeter
    function gapLoss(Pos[] calldata ps, uint160 r, uint256 sqUp, uint256 sqDn, uint256 gap) external pure returns (uint256 worst) {
        uint256 W = 1e18;
        // forge-lint: disable-next-line(unsafe-typecast)
        uint160 rU = uint160(FullMath.mulDiv(r, sqUp, W)); uint160 rD = uint160(FullMath.mulDiv(r, sqDn, W));
        uint256 v0; uint256 x0; uint256 vU; uint256 vD;
        for (uint256 i; i < ps.length; i++) {
            uint160 a = TickMath.getSqrtPriceAtTick(ps[i].lo); uint160 b = TickMath.getSqrtPriceAtTick(ps[i].hi);
            (uint256 x,) = CanaryMath.holdings(ps[i].L, a, b, r);
            v0 += CanaryMath.valueAtR(ps[i].L, a, b, r); x0 += CanaryMath.toToken1(x, r);
            vU += CanaryMath.valueAtR(ps[i].L, a, b, rU); vD += CanaryMath.valueAtR(ps[i].L, a, b, rD);
        }
        if (v0 == 0) return 0;
        int256 d = int256(FullMath.mulDiv(x0, W, v0));
        int256 hU = int256(FullMath.mulDiv(vU, W, v0)) - int256(W) - d * int256(gap) / int256(W);
        int256 hD = int256(FullMath.mulDiv(vD, W, v0)) - int256(W) + d * int256(gap) / int256(W);
        int256 m = hU < hD ? hU : hD;
        // forge-lint: disable-next-line(unsafe-typecast)
        worst = m < 0 ? uint256(-m) : 0;
    }

    /// @inheritdoc ICanaryMeter
    function recover(bytes32 digest, bytes calldata sig) external pure returns (address a) {
        (a,,) = ECDSA.tryRecover(digest, sig);
    }
}
