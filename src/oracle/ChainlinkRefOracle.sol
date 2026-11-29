// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {BitMath} from "v4-core/libraries/BitMath.sol";
import {IRefOracle} from "../interfaces/IRefOracle.sol";

interface IAggregatorV3 {
    function decimals() external view returns (uint8);
    function latestRoundData() external view returns (uint80, int256 answer, uint256, uint256 updatedAt, uint80);
}

// chainlink answer -> sqrtPriceX96 of token1/token0 in raw units (so decimals matter)
// ported from the prototype, mostly the same maths. the hook decides what "too old" means, not this
contract ChainlinkRefOracle is IRefOracle {
    IAggregatorV3 public immutable feed;
    bool public immutable invert; // feed quotes token0 per token1 instead
    uint256 internal immutable NUM; // 10^(dec1 + (invert ? feedDecimals : 0))
    uint256 internal immutable DEN; // 10^(dec0 + (invert ? 0 : feedDecimals))

    constructor(IAggregatorV3 feed_, uint8 dec0, uint8 dec1, bool invert_) {
        feed = feed_;
        invert = invert_;
        uint8 fd = feed_.decimals();
        require(dec0 <= 30 && dec1 <= 30 && fd <= 30, "decimals");
        NUM = 10 ** (uint256(dec1) + (invert_ ? fd : 0));
        DEN = 10 ** (uint256(dec0) + (invert_ ? 0 : fd));
    }

    function latest() external view returns (uint160 sqrtPriceX96, uint256 updatedAt) {
        (, int256 a,, uint256 t,) = feed.latestRoundData();
        if (a <= 0) return (0, t); // hook reads price 0 as "no reference"
        uint256 num = invert ? NUM : uint256(a) * NUM;
        uint256 den = invert ? uint256(a) * DEN : DEN;
        // this reverts if the price is huge (> 2^64 raw). fine, the hook treats a revert as a bad feed
        uint256 priceX192 = FullMath.mulDiv(num, 1 << 192, den);
        uint256 r = _sqrt(priceX192);
        if (r == 0 || r > type(uint160).max) return (0, t);
        return (uint160(r), t);
    }

    // floor sqrt, newton with a decent first guess
    function _sqrt(uint256 x) internal pure returns (uint256 z) {
        if (x == 0) return 0;
        z = 1 << ((uint256(BitMath.mostSignificantBit(x)) + 1) >> 1); // cast first, the uint8 + 1 overflows at msb 255
        for (uint256 i; i < 7; ++i) {
            z = (z + x / z) >> 1;
        }
        uint256 w = x / z;
        if (w < z) z = w;
    }
}
