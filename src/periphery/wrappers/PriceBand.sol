// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

interface IUsdFeed {
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

interface IV3Slot0 {
    function slot0() external view returns (uint160, int24, uint16, uint16, uint16, uint8, bool);
}

// for wrappers that trade or add liquidity on a mainnet USDC / WETH v3 pool: refuse when that pool is away from the
// ETH / USD feed. without it, pushing the pool first makes the wrapper trade or join at the pushed price
abstract contract PriceBand {
    uint256 public constant BAND_BPS = 100;
    uint256 public constant FEED_MAX_AGE = 3900;

    IUsdFeed public immutable feed; // 8 decimals
    IV3Slot0 public immutable market; // token0 USDC, token1 WETH

    error OffPrice(uint256 offBps);
    error StaleFeed();

    constructor(IUsdFeed f, IV3Slot0 m) {
        feed = f;
        market = m;
    }

    // dollars per ETH, 8 decimals, after checking the market agrees
    function _checkedPrice() internal view returns (uint256 usd8) {
        (, int256 answer,, uint256 updated,) = feed.latestRoundData();
        if (answer <= 0 || block.timestamp - updated > FEED_MAX_AGE) revert StaleFeed();
        usd8 = uint256(answer);
        (uint160 sp,,,,,,) = market.slot0();
        uint256 raw = (uint256(sp) * sp) >> 96; // WETH wei per USDC unit, x96
        uint256 pool = (1e20 * (1 << 96)) / raw;
        uint256 off = ((pool > usd8 ? pool - usd8 : usd8 - pool) * 10_000) / usd8;
        if (off > BAND_BPS) revert OffPrice(off);
    }
}
