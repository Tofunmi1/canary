// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

// what a normal user needs to swap and to put their own range in the pool, on the LOCAL chain. a real deployment
// would use uniswap's own router and position manager. unlike the v4-core test helpers these hold a trader to a
// minimum, and a position to its owner. not audited

interface ITokenPull {
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

abstract contract Settles is IUnlockCallback {
    using PoolIdLibrary for PoolKey;

    IPoolManager public immutable manager;
    PoolKey internal key;

    error NotManager();
    error Expired();

    constructor(IPoolManager m, PoolKey memory k) {
        (manager, key) = (m, k);
    }

    modifier inTime(uint256 deadline) {
        if (block.timestamp > deadline) revert Expired();
        _;
    }

    // negative = the user owes it, positive = it goes to the user
    function _square(address user, Currency c, int128 amount) internal {
        if (amount < 0) {
            manager.sync(c);
            require(ITokenPull(Currency.unwrap(c)).transferFrom(user, address(manager), uint128(-amount)), "pull");
            manager.settle();
        } else if (amount > 0) {
            manager.take(c, user, uint128(amount));
        }
    }
}

contract LocalRouter is Settles {
    struct Order {
        address trader;
        bool zeroForOne;
        int256 specified; // negative: pay exactly this much. positive: receive exactly this much
        uint256 limit; // least to receive, or most to pay
        bool quoteOnly;
    }

    error TooLittleOut(uint256 got, uint256 least);
    error TooMuchIn(uint256 need, uint256 most);
    error PoolCantFill();
    error Quoted(uint256 paid, uint256 got, uint160 sqrtAfter);

    event Swapped(address indexed trader, bool zeroForOne, uint256 paid, uint256 got);

    constructor(IPoolManager m, PoolKey memory k) Settles(m, k) {}

    // the whole swap, run and thrown away. needs no tokens and no approval
    function quote(bool zeroForOne, int256 specified) external returns (uint256 paid, uint256 got, uint160 sqrtAfter) {
        try manager.unlock(abi.encode(Order(msg.sender, zeroForOne, specified, 0, true))) {}
        catch (bytes memory why) {
            if (bytes4(why) == Quoted.selector) {
                assembly ("memory-safe") {
                    paid := mload(add(why, 36))
                    got := mload(add(why, 68))
                    sqrtAfter := mload(add(why, 100))
                }
                return (paid, got, sqrtAfter);
            }
            assembly ("memory-safe") {
                revert(add(why, 32), mload(why))
            }
        }
        revert PoolCantFill();
    }

    function swap(bool zeroForOne, int256 specified, uint256 limit, uint256 deadline)
        external
        inTime(deadline)
        returns (uint256 paid, uint256 got)
    {
        bytes memory ret = manager.unlock(abi.encode(Order(msg.sender, zeroForOne, specified, limit, false)));
        return abi.decode(ret, (uint256, uint256));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        if (msg.sender != address(manager)) revert NotManager();
        Order memory o = abi.decode(raw, (Order));
        BalanceDelta d = manager.swap(
            key,
            IPoolManager.SwapParams(
                o.zeroForOne, o.specified, o.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            ),
            ""
        );
        (int128 inRaw, int128 outRaw) = o.zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        uint256 paid = uint128(-inRaw);
        uint256 got = uint128(outRaw);
        // all of it or nothing: a swap that ran out of pool is not what was asked for
        if (o.specified < 0 ? paid != uint256(-o.specified) : got != uint256(o.specified)) revert PoolCantFill();
        if (o.quoteOnly) {
            (uint160 after_,,,) = StateLibrary.getSlot0(manager, PoolIdLibrary.toId(key));
            revert Quoted(paid, got, after_);
        }
        if (o.specified < 0) {
            if (got < o.limit) revert TooLittleOut(got, o.limit);
        } else if (paid > o.limit) {
            revert TooMuchIn(paid, o.limit);
        }
        _square(o.trader, key.currency0, d.amount0());
        _square(o.trader, key.currency1, d.amount1());
        emit Swapped(o.trader, o.zeroForOne, paid, got);
        return abi.encode(paid, got);
    }
}

// one position per owner and range, held under a salt made from the owner. nobody else can reach it
contract LocalPositions is Settles {
    struct Change {
        address owner;
        int24 lo;
        int24 hi;
        int256 liquidity;
        uint256 limit0; // adding: most to pay. removing: least to receive
        uint256 limit1;
    }

    error Slippage();
    error NotYours();

    // amounts are signed from the owner's side and INCLUDE the fees, which are also given on their own
    event Changed(
        address indexed owner, int24 lo, int24 hi, int256 liquidity, int256 amount0, int256 amount1, uint256 fee0, uint256 fee1
    );

    mapping(bytes32 => uint128) public held;

    constructor(IPoolManager m, PoolKey memory k) Settles(m, k) {}

    function id(address owner, int24 lo, int24 hi) public pure returns (bytes32) {
        return keccak256(abi.encode(owner, lo, hi));
    }

    function add(int24 lo, int24 hi, uint128 liquidity, uint256 max0, uint256 max1, uint256 deadline)
        external
        inTime(deadline)
        returns (int256 amount0, int256 amount1)
    {
        require(liquidity != 0, "nothing");
        held[id(msg.sender, lo, hi)] += liquidity;
        return _change(Change(msg.sender, lo, hi, int256(uint256(liquidity)), max0, max1));
    }

    // fees always come out with it
    function remove(int24 lo, int24 hi, uint128 liquidity, uint256 min0, uint256 min1, uint256 deadline)
        external
        inTime(deadline)
        returns (int256 amount0, int256 amount1)
    {
        bytes32 k = id(msg.sender, lo, hi);
        if (liquidity == 0 || held[k] < liquidity) revert NotYours();
        held[k] -= liquidity;
        return _change(Change(msg.sender, lo, hi, -int256(uint256(liquidity)), min0, min1));
    }

    function collect(int24 lo, int24 hi) external returns (int256 amount0, int256 amount1) {
        if (held[id(msg.sender, lo, hi)] == 0) revert NotYours();
        return _change(Change(msg.sender, lo, hi, 0, 0, 0));
    }

    function _change(Change memory c) private returns (int256, int256) {
        return abi.decode(manager.unlock(abi.encode(c)), (int256, int256));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        if (msg.sender != address(manager)) revert NotManager();
        Change memory c = abi.decode(raw, (Change));
        (BalanceDelta d, BalanceDelta fees) = manager.modifyLiquidity(
            key,
            IPoolManager.ModifyLiquidityParams(c.lo, c.hi, c.liquidity, bytes32(uint256(uint160(c.owner)))),
            ""
        );
        // limits are on the principal: fees must not hide a worse price
        int256 p0 = int256(d.amount0()) - fees.amount0();
        int256 p1 = int256(d.amount1()) - fees.amount1();
        if (c.liquidity > 0) {
            if (uint256(-p0) > c.limit0 || uint256(-p1) > c.limit1) revert Slippage();
        } else if (c.liquidity < 0) {
            if (uint256(p0) < c.limit0 || uint256(p1) < c.limit1) revert Slippage();
        }
        _square(c.owner, key.currency0, d.amount0());
        _square(c.owner, key.currency1, d.amount1());
        emit Changed(
            c.owner, c.lo, c.hi, c.liquidity, d.amount0(), d.amount1(),
            uint128(fees.amount0()), uint128(fees.amount1())
        );
        return abi.encode(int256(d.amount0()), int256(d.amount1()));
    }
}
