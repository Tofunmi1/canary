// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId} from "v4-core/types/PoolId.sol";

/// @notice A liquidity position of a sleeve (ticks and liquidity).
struct Pos { int24 lo; int24 hi; uint128 L; }

/// @notice What a pool's hook calls to have its swaps metered by a CanaryMeter module. The interface is kept on an old
/// pragma so hooks built with an older compiler (CanaryHook, 0.8.26) can call a meter built with the latest one.
interface ICanaryMeter {
    /// @notice Register `key` for metering. Only the pool's own hook (address(key.hooks)) may call, once, after the pool
    /// is initialised. Centres the bucket grid on the current price.
    function init(PoolKey calldata key) external;

    /// @notice Call from the hook's afterSwap with the start state it cached in beforeSwap (TransientSlots): pool price,
    /// tick and direction before the swap, the input token's feeGrowthGlobal (X128) and the active liquidity.
    /// Only address(key.hooks) may call, so a caller can only ever write its own pools (the hook is part of the pool id).
    /// A pool that was never registered is ignored, so a swap is never blocked by the meter.
    function record(
        PoolKey calldata key,
        uint160 sqrtPriceStartX96,
        int24 tickStart,
        bool zeroForOne,
        uint256 growthStartX128,
        uint128 liquidityStart
    ) external;

    /// @notice Fee growth per unit liquidity (X96 lanes, wrapping mod 2^128) in all buckets overlapping [lo, hi).
    function growthInTicks(PoolId id, int24 tickLower, int24 tickUpper) external view returns (uint256, uint256);

    /// @notice True if [lo, hi) is a whole number of buckets inside the grid, so growthInTicks over it is exact.
    function aligned(PoolId id, int24 tickLower, int24 tickUpper) external view returns (bool);

    function width() external view returns (int24);

    /// @notice Worst hedged loss (WAD fraction of the positions' value at r) if the reference price gaps up or down by `gap`
    /// (WAD), delta fixed at r. sqUp / sqDn are sqrt(1 +- gap) in WAD. Principal only; pure, so the hook (size-limited) can
    /// call it for any sleeve.
    function gapLoss(Pos[] calldata ps, uint160 r, uint256 sqUp, uint256 sqDn, uint256 gap) external pure returns (uint256);

    /// @notice ECDSA recovery, kept out of the size-limited hook. Pure. Returns address(0) for a malformed signature.
    function recover(bytes32 digest, bytes calldata sig) external pure returns (address);
}
