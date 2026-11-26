// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {BitMath} from "v4-core/libraries/BitMath.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";

import {CanaryBase} from "./CanaryBase.sol";
import {IRefOracle} from "./interfaces/IRefOracle.sol";
import {Liq} from "./lib/Liq.sol";
import "./lib/Types.sol";

// depositor books: bootstrap, proportional deposit, in kind exit, refill. deposit and exit never read the oracle
contract LogicBooks is CanaryBase {
    using StateLibrary for IPoolManager;

    using SafeCast for uint256;

    constructor(IPoolManager m, Currency a, Currency b, uint24 f, int24 sp, IRefOracle o, address ad, Config memory c)
        CanaryBase(m, a, b, f, sp, o, ad, c)
    {}

    modifier lock() {
        if (locked) revert Locked();
        locked = true;
        _;
        locked = false;
    }

    function createBook() external lock returns (uint8 book) {
        if (msg.sender != admin) revert NotAdmin();
        book = bookCount;
        if (book >= MAX_BOOKS) revert TooMany();
        bookCount = book + 1;
    }

    function bootstrap(uint8 book, uint256 max0, uint256 max1, address to) external lock returns (uint256 units) {
        if (book >= bookCount) revert BadRange();
        if (books[book].units != 0) revert AlreadyBootstrapped();
        units = abi.decode(manager.unlock(abi.encode(A_BOOT, abi.encode(book, msg.sender, max0, max1))), (uint256));
        unitsOf[book][to] = units;
        books[book].units = units;
    }

    // buy as much full range liquidity as (a0, a1) pays for at the pool price. returns what it cost
    function _addReserve(uint8 book, uint256 a0, uint256 a1) internal returns (uint128 l, uint256 o0, uint256 o1) {
        (uint160 spot,,,) = manager.getSlot0(_pid());
        l = Liq.forAmounts(spot, sqrtMin, sqrtMax, a0, a1);
        if (l == 0) return (0, 0, 0);
        (BalanceDelta d, BalanceDelta fees) = _modify(RES_LO, RES_HI, int256(uint256(l)), _rsalt(book));
        books[book].reserveL += l;
        _routeFees(book, fees);
        (int256 p0, int256 p1) = _principalDelta(d, fees);
        o0 = uint256(-p0);
        o1 = uint256(-p1);
        if (o0 > a0 || o1 > a1) revert Slippage();
    }

    function _boot(bytes calldata p) internal returns (bytes memory) {
        (uint8 book, address payer, uint256 max0, uint256 max1) = abi.decode(p, (uint8, address, uint256, uint256));
        (uint128 l, uint256 o0, uint256 o1) = _addReserve(book, max0, max1);
        if (l == 0) revert ZeroShares();
        _pull(C0, payer, o0);
        _pull(C1, payer, o1);
        emit Deposit(book, payer, l, o0, o1);
        return abi.encode(uint256(l));
    }
}
