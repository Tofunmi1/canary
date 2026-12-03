// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {IRefOracle} from "../../src/interfaces/IRefOracle.sol";

// pretend things for the LOCAL chain only. nothing here belongs anywhere near real money

contract LocalToken {
    string public symbol;
    uint8 public constant decimals = 18;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function name_(string calldata s) external {
        require(bytes(symbol).length == 0);
        symbol = s;
    }

    // anyone can mint, its a test token
    function mint(address to, uint256 a) external { balanceOf[to] += a; }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}

contract LocalFeed is IRefOracle {
    uint160 public p;
    uint256 public t;

    function set(uint160 p_) external {
        p = p_;
        t = block.timestamp;
    }

    function latest() external view returns (uint160, uint256) {
        return (p, t);
    }
}

interface ISampled {
    function sample(uint32 id) external;
}

interface IRun {
    function run(uint32 id, bytes calldata data) external;
}

// made up traders and a made up price feed in one. one step: move the price, trade back and forth so ranges earn
// something, tell the feed, and (like a keeper) let the strategies take a volatility sample
contract LocalMarket {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    IPoolManager immutable manager;
    PoolSwapTest immutable router;
    LocalFeed immutable feed;
    PoolKey key;

    constructor(IPoolManager m, PoolSwapTest r, LocalFeed f, PoolKey memory k) {
        (manager, router, feed, key) = (m, r, f, k);
        LocalToken(Currency.unwrap(k.currency0)).approve(address(r), type(uint256).max);
        LocalToken(Currency.unwrap(k.currency1)).approve(address(r), type(uint256).max);
    }

    function step(int24 move, uint256 trips, uint256 size, uint32[] calldata ids, address[] calldata strategies, bool act, address hook)
        external
    {
        (, int24 tick,,) = manager.getSlot0(key.toId());
        int24 target = tick + move;
        _to(target);
        for (uint256 i; i < trips; ++i) {
            _swap(true, size);
            _swap(false, size * _price() / 1e18);
        }
        _to(target);
        (uint160 spot,,,) = manager.getSlot0(key.toId());
        feed.set(spot);
        for (uint256 i; i < ids.length; ++i) {
            try ISampled(strategies[i]).sample(ids[i]) {} catch {}
            if (act) {
                try IRun(hook).run(ids[i], "") {} catch {}
            }
        }
    }

    // token1 per token0, 18 decimals both
    function _price() private view returns (uint256) {
        (uint160 s,,,) = manager.getSlot0(key.toId());
        return ((uint256(s) * uint256(s) >> 96) * 1e18) >> 96; // squared first would overflow with 1e18 on top
    }

    function _to(int24 target) private {
        uint160 limit = TickMath.getSqrtPriceAtTick(target);
        (uint160 s,,,) = manager.getSlot0(key.toId());
        if (s == limit) return;
        _swapTo(s > limit, 1e30, limit);
    }

    function _swap(bool zeroForOne, uint256 amountIn) private {
        _swapTo(zeroForOne, amountIn, zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1);
    }

    function _swapTo(bool zeroForOne, uint256 amountIn, uint160 limit) private {
        router.swap(
            key,
            IPoolManager.SwapParams(zeroForOne, -int256(amountIn), limit),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
    }
}
