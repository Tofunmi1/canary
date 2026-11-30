// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {LabTok, LabFeed} from "./LabTok.sol";
import {LabMath} from "./LabMath.sol";

// everybody else in the market trades through here, retail and arbitrage alike, so a strategy cant tell them apart
// by sender. two rules keep strategies honest:
//   retail gives a minimum: if the strategy makes the trade worse than that, the trader goes elsewhere
//   arbitrage only happens if it makes money at the feed price after whatever the strategy did to it
contract LabRouter {
    IPoolManager public immutable manager;
    LabFeed public immutable feed;
    address public immutable lab;

    error WorseThanElsewhere();
    error NotProfitable();
    error Quote(uint256 out);

    constructor(IPoolManager m, LabFeed f) {
        manager = m;
        feed = f;
        lab = msg.sender;
    }

    // exact input, sold into the pool. returns what came out
    function retail(PoolKey calldata k, bool zeroForOne, uint256 amountIn, uint256 minOut) external returns (uint256) {
        uint256 limit = zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        return abi.decode(_go(abi.encode(k, zeroForOne, amountIn, uint160(limit), minOut, uint8(0))), (uint256));
    }

    // same trade, rolled back
    function quote(PoolKey calldata k, bool zeroForOne, uint256 amountIn) external returns (uint256) {
        uint256 limit = zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        try manager.unlock(abi.encode(k, zeroForOne, amountIn, uint160(limit), uint256(0), uint8(2))) {
            revert();
        } catch (bytes memory why) {
            if (bytes4(why) != Quote.selector) return 0;
            uint256 out;
            assembly ("memory-safe") {
                out := mload(add(why, 36))
            }
            return out;
        }
    }

    function arbitrage(PoolKey calldata k, bool zeroForOne, uint256 amountIn, uint160 target) external {
        _go(abi.encode(k, zeroForOne, amountIn, target, uint256(0), uint8(1)));
    }

    function _go(bytes memory d) private returns (bytes memory) {
        require(msg.sender == lab);
        return manager.unlock(d);
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        require(msg.sender == address(manager));
        (PoolKey memory k, bool z, uint256 amt, uint160 limit, uint256 minOut, uint8 kind) =
            abi.decode(raw, (PoolKey, bool, uint256, uint160, uint256, uint8));
        BalanceDelta d = manager.swap(k, IPoolManager.SwapParams(z, -int256(amt), limit), "");
        uint256 paid = uint128(-(z ? d.amount0() : d.amount1()));
        uint256 got = uint128(z ? d.amount1() : d.amount0());
        if (kind == 2) revert Quote(got);
        if (kind == 0 && got < minOut) revert WorseThanElsewhere();
        if (kind == 1) {
            uint160 f = feed.truth();
            uint256 vIn = LabMath.in1(z ? paid : 0, z ? 0 : paid, f);
            uint256 vOut = LabMath.in1(z ? 0 : got, z ? got : 0, f);
            if (vOut <= vIn) revert NotProfitable();
        }
        _settle(z ? k.currency0 : k.currency1, paid);
        manager.take(z ? k.currency1 : k.currency0, address(this), got);
        return abi.encode(got);
    }

    function _settle(Currency c, uint256 a) private {
        manager.sync(c);
        LabTok(Currency.unwrap(c)).transfer(address(manager), a);
        manager.settle();
    }
}
