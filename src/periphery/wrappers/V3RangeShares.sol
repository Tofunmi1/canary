// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {TickMath} from "v4-core/libraries/TickMath.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";
import {PairShares} from "./PairShares.sol";
import {PriceBand, IUsdFeed, IV3Slot0} from "./PriceBand.sol";

interface INpm {
    struct Mint {
        address token0;
        address token1;
        uint24 fee;
        int24 tickLower;
        int24 tickUpper;
        uint256 amount0Desired;
        uint256 amount1Desired;
        uint256 amount0Min;
        uint256 amount1Min;
        address recipient;
        uint256 deadline;
    }
    struct Inc {
        uint256 tokenId;
        uint256 amount0Desired;
        uint256 amount1Desired;
        uint256 amount0Min;
        uint256 amount1Min;
        uint256 deadline;
    }
    struct Dec {
        uint256 tokenId;
        uint128 liquidity;
        uint256 amount0Min;
        uint256 amount1Min;
        uint256 deadline;
    }
    struct Col {
        uint256 tokenId;
        address recipient;
        uint128 amount0Max;
        uint128 amount1Max;
    }
    function mint(Mint calldata) external returns (uint256 id, uint128 L, uint256 a0, uint256 a1);
    function increaseLiquidity(Inc calldata) external returns (uint128 L, uint256 a0, uint256 a1);
    function decreaseLiquidity(Dec calldata) external returns (uint256 a0, uint256 a1);
    function collect(Col calldata) external returns (uint256 a0, uint256 a1);
    function positions(uint256)
        external
        view
        returns (uint96, address, address, address, uint24, int24, int24, uint128 liquidity, uint256, uint256, uint128, uint128);
}

// ANOTHER POOL: one range on the Uniswap v3 USDC / WETH 0.05% pool, as a pair receipt. fees stay inside until
// someone leaves. joining and redeeming are both held to the price band; moving shares around never is
contract V3RangeShares is PairShares, PriceBand {
    INpm public immutable npm;
    int24 public immutable lo;
    int24 public immutable hi;
    uint256 public positionId;

    error GrewTooLittle();

    constructor(INpm npm_, address usdc, address weth, IUsdFeed f, IV3Slot0 m, int24 lo_, int24 hi_)
        PairShares(usdc, weth)
        PriceBand(f, m)
    {
        npm = npm_;
        (lo, hi) = (lo_, hi_);
    }

    function _liquidity() internal view returns (uint128 L) {
        if (positionId != 0) (,,,,,,, L,,,,) = npm.positions(positionId);
    }

    function _collectAll() private {
        if (positionId != 0) npm.collect(INpm.Col(positionId, address(this), type(uint128).max, type(uint128).max));
    }

    // tokens behind L at the pool price, rounded up
    function _amounts(uint128 L) private view returns (uint256 a0, uint256 a1) {
        (uint160 p,,,,,,) = market.slot0();
        uint160 sa = TickMath.getSqrtPriceAtTick(lo);
        uint160 sb = TickMath.getSqrtPriceAtTick(hi);
        uint160 c = p < sa ? sa : (p > sb ? sb : p);
        a0 = SqrtPriceMath.getAmount0Delta(c, sb, L, true);
        a1 = SqrtPriceMath.getAmount1Delta(sa, c, L, true);
    }

    function _enter(uint256 max0, uint256 max1) internal override returns (uint256 shares) {
        _checkedPrice();
        _collectAll();
        return totalSupply == 0 ? _first(max0, max1) : _more(max0, max1);
    }

    function _first(uint256 max0, uint256 max1) private returns (uint256 shares) {
        uint256 had0 = _bal(token0);
        uint256 had1 = _bal(token1);
        _pull(token0, max0);
        _pull(token1, max1);
        _approve(token0, address(npm), max0);
        _approve(token1, address(npm), max1);
        uint128 L;
        if (positionId == 0) {
            (positionId, L,,) =
                npm.mint(INpm.Mint(token0, token1, 500, lo, hi, max0, max1, 0, 0, address(this), block.timestamp));
        } else {
            (L,,) = npm.increaseLiquidity(INpm.Inc(positionId, max0, max1, 0, 0, block.timestamp));
        }
        _approve(token0, address(npm), 0);
        _approve(token1, address(npm), 0);
        // what the range didnt take goes straight back
        _send(token0, msg.sender, _bal(token0) - had0);
        _send(token1, msg.sender, _bal(token1) - had1);
        return L;
    }

    // `shares / supply` of everything: that much more liquidity AND that much more of whatever sits loose
    function _more(uint256 max0, uint256 max1) private returns (uint256 shares) {
        uint256 supply = totalSupply;
        uint128 L = _liquidity();
        uint256 loose0 = _bal(token0);
        uint256 loose1 = _bal(token1);
        (uint256 in0, uint256 in1) = _amounts(L);
        in0 += loose0;
        in1 += loose1;
        uint256 by0 = in0 == 0 ? type(uint256).max : (max0 * supply) / in0;
        uint256 by1 = in1 == 0 ? type(uint256).max : (max1 * supply) / in1;
        shares = by0 < by1 ? by0 : by1;
        shares -= shares / 100_000 + 1; // room for rounding, so the pull stays inside the maxes

        uint128 addL = uint128(_up(L, shares, supply));
        (uint256 need0, uint256 need1) = _amounts(addL);
        uint256 keep0 = loose0 + _up(loose0, shares, supply);
        uint256 keep1 = loose1 + _up(loose1, shares, supply);
        _pull(token0, max0);
        _pull(token1, max1);
        if (addL != 0) {
            _approve(token0, address(npm), need0 + 2);
            _approve(token1, address(npm), need1 + 2);
            (uint128 got,,) = npm.increaseLiquidity(INpm.Inc(positionId, need0 + 2, need1 + 2, 0, 0, block.timestamp));
            _approve(token0, address(npm), 0);
            _approve(token1, address(npm), 0);
            if (got < addL - addL / 1_000_000) revert GrewTooLittle();
        }
        // underflow here = the maxes didnt cover the fraction
        _send(token0, msg.sender, _bal(token0) - keep0);
        _send(token1, msg.sender, _bal(token1) - keep1);
    }

    function _leave(uint256 shares, uint256 supply, address to) internal override {
        // what comes out is the mix at the pool price, and canary SCORES positions by trying a redeem. a pushed pool
        // would make the trial read high, so out of band it refuses. canary exits move shares and never come here
        _checkedPrice();
        _collectAll();
        uint256 out0 = (_bal(token0) * shares) / supply;
        uint256 out1 = (_bal(token1) * shares) / supply;
        uint128 cut = uint128((uint256(_liquidity()) * shares) / supply);
        if (cut != 0) {
            (uint256 d0, uint256 d1) = npm.decreaseLiquidity(INpm.Dec(positionId, cut, 0, 0, block.timestamp));
            _collectAll();
            out0 += d0;
            out1 += d1;
        }
        _send(token0, to, out0);
        _send(token1, to, out1);
    }
}
