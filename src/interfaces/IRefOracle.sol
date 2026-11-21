// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

/// @notice Reference price source behind a swappable interface (spec item 5).
/// The hook never uses the pool's own price as the reference. A push feed sits behind this interface first; a pull feed can replace it later.
interface IRefOracle {
    /// @return sqrtPriceX96 reference price as sqrt(token1/token0) in Q64.96
    /// @return updatedAt timestamp of the latest primary-feed round
    function latest() external view returns (uint160 sqrtPriceX96, uint256 updatedAt);
}
