// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {LabTok} from "./LabTok.sol";

// a swap log gives both amounts and the price afterwards, but not HOW the trade was asked for. this tries one way
// and keeps it only if all three come out exactly as the chain had them. otherwise nothing happens
contract ReplayRouter {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    struct Want {
        uint256 amountIn;
        uint256 amountOut;
        uint160 price;
    }

    IPoolManager public immutable manager;

    error NotWhatHappened();

    constructor(IPoolManager m) {
        manager = m;
    }

    // want.price == 0: dont check, just do it
    function swap(PoolKey calldata k, IPoolManager.SwapParams calldata p, Want calldata want) external {
        manager.unlock(abi.encode(k, p, want));
    }

    // add or remove liquidity as this contract. adding can still pay OUT, when the position's waiting fees are
    // more than the new money needed. v4's own test router asserts that cant happen, real history says it does
    function modify(PoolKey calldata k, int24 lo, int24 hi, int256 dL, bytes32 salt) external {
        manager.unlock(abi.encode(k, IPoolManager.ModifyLiquidityParams(lo, hi, dL, salt)));
    }

    function _modify(bytes calldata raw) private {
        (PoolKey memory k, IPoolManager.ModifyLiquidityParams memory p) =
            abi.decode(raw, (PoolKey, IPoolManager.ModifyLiquidityParams));
        (BalanceDelta d,) = manager.modifyLiquidity(k, p, "");
        _square(k.currency0, d.amount0());
        _square(k.currency1, d.amount1());
    }

    function _square(Currency c, int128 a) private {
        if (a > 0) {
            manager.take(c, address(this), uint128(a));
        } else if (a < 0) {
            manager.sync(c);
            LabTok(Currency.unwrap(c)).transfer(address(manager), uint128(-a));
            manager.settle();
        }
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        require(msg.sender == address(manager));
        // (key, liquidity params) is shorter than (key, swap params, want)
        if (raw.length == 9 * 32) {
            _modify(raw);
            return "";
        }
        (PoolKey memory k, IPoolManager.SwapParams memory p, Want memory want) =
            abi.decode(raw, (PoolKey, IPoolManager.SwapParams, Want));
        BalanceDelta d = manager.swap(k, p, "");
        uint256 paid = uint128(-(p.zeroForOne ? d.amount0() : d.amount1()));
        uint256 got = uint128(p.zeroForOne ? d.amount1() : d.amount0());
        if (want.price != 0) {
            (uint160 after_,,,) = manager.getSlot0(k.toId());
            if (after_ != want.price || paid != want.amountIn || got != want.amountOut) revert NotWhatHappened();
        }
        Currency cin = p.zeroForOne ? k.currency0 : k.currency1;
        manager.sync(cin);
        LabTok(Currency.unwrap(cin)).transfer(address(manager), paid);
        manager.settle();
        manager.take(p.zeroForOne ? k.currency1 : k.currency0, address(this), got);
        return "";
    }
}
