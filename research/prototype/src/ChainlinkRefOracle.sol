// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {IRefOracle} from "./CanaryHook.sol";

interface IAggregatorV3 {
    function decimals() external view returns (uint8);
    function latestRoundData() external view returns (uint80, int256 answer, uint256, uint256 updatedAt, uint80);
}

/// @title ChainlinkRefOracle
/// @notice Adapts a Chainlink price feed to Canary's reference price (sqrt price X96, token1 per token0, raw units, with the
/// time of the last round). Canary marks sleeves, twins and deposits at this price and never at pool spot: a pool price can be
/// pushed for a block (about $220 at median depth for 1% in our data), a feed round cannot.
/// The checkpoint cadence is the feed's own: the hook checkpoints on the first swap after each new round, so the feed's
/// deviation threshold and heartbeat set the judge's resolution (0.5% / 1h gives rank agreement 0.87 with the continuous hedge,
/// 0.25% gives 0.98; see research/CANARY_JUDGE_REPLAY.md).
/// @dev `invert` is for a feed that quotes token0 per token1. A non-positive answer is returned as price 0, which the hook treats
/// as no reference (deposits and intents revert, swaps are never blocked). Pairs without a feed need a different source.
contract ChainlinkRefOracle is IRefOracle {
    IAggregatorV3 public immutable feed;
    uint256 internal immutable NUM_SCALE; // 10^(dec1 + (invert ? feedDecimals : 0))
    uint256 internal immutable DEN_SCALE; // 10^(dec0 + (invert ? 0 : feedDecimals))
    bool public immutable invert;

    constructor(IAggregatorV3 _feed, uint8 dec0, uint8 dec1, bool _invert) {
        feed = _feed;
        invert = _invert;
        uint8 fd = _feed.decimals();
        require(dec0 <= 30 && dec1 <= 30 && fd <= 30, "decimals");
        NUM_SCALE = 10 ** (uint256(dec1) + (_invert ? fd : 0));
        DEN_SCALE = 10 ** (uint256(dec0) + (_invert ? 0 : fd));
    }

    function latest() external view returns (uint160 sqrtPriceX96, uint256 updatedAt) {
        (, int256 a,, uint256 t,) = feed.latestRoundData();
        if (a <= 0) return (0, t);
        // raw price = answer * 10^dec1 / 10^(feedDecimals + dec0), or its inverse for an inverted feed
        uint256 num = invert ? NUM_SCALE : uint256(a) * NUM_SCALE;
        uint256 den = invert ? uint256(a) * DEN_SCALE : DEN_SCALE;
        uint256 priceX192 = FullMath.mulDiv(num, 1 << 192, den);
        uint256 r = _sqrt(priceX192);
        if (r == 0 || r > type(uint160).max) return (0, t);
        // forge-lint: disable-next-line(unsafe-typecast)
        return (uint160(r), t); // r <= max checked above
    }

    /// @dev floor(sqrt(x)), Babylonian.
    function _sqrt(uint256 x) internal pure returns (uint256 r) {
        if (x == 0) return 0;
        r = x;
        uint256 y = (x >> 1) + 1;
        while (y < r) {
            r = y;
            y = (x / y + y) >> 1;
        }
    }
}
