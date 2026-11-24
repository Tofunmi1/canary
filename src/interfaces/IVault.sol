// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

// the three ERC-4626 calls we make. we never ask a vault what its shares are worth
interface IVault {
    function asset() external view returns (address);
    function deposit(uint256 assets, address receiver) external returns (uint256 shares);
    function redeem(uint256 shares, address receiver, address owner) external returns (uint256 assets);
}

// for a receipt whose redeemed tokens dont show what it is exposed to (it owes something). the token0 amount that
// `shares` moves with: positive = like holding it, negative = like owing it. as trusted as the rest of the wrapper
interface IExposure {
    function exposure(uint256 shares) external view returns (int256 token0Amount);
}

// a receipt over BOTH pool tokens. same redeem signature as above (it sends both tokens, the hook counts balances).
// it must not have asset(), that is how the two are told apart
interface IPair {
    function pairTokens() external view returns (address token0, address token1);
    // pull what it needs, up to (max0, max1), from the caller and mint shares to receiver
    function join(uint256 max0, uint256 max1, address receiver) external returns (uint256 shares);
}
