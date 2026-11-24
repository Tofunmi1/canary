// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

// where the reference price comes from, behind an interface so the feed can be swapped later.
// the hook never uses its own pool's price as the reference
interface IRefOracle {
    // sqrt(token1/token0) in Q64.96, and when the feed last updated
    function latest() external view returns (uint160 sqrtPriceX96, uint256 updatedAt);
}
