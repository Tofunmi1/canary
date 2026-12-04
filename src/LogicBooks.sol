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

    // the first deposit into a book. nothing exists to take a share of yet, so everything goes into the full range
    // reserve and the units minted are the liquidity added. from then on units are shares of the whole book
    function bootstrap(uint8 book, uint256 max0, uint256 max1, address to) external lock returns (uint256 units) {
        if (book >= bookCount) revert BadRange();
        if (books[book].units != 0) revert AlreadyBootstrapped();
        units = abi.decode(manager.unlock(abi.encode(A_BOOT, abi.encode(book, msg.sender, max0, max1))), (uint256));
        unitsOf[book][to] = units;
        books[book].units = units;
    }

    // deposit pays for `units` with a share of EVERYTHING the book holds, in both tokens:
    //
    //   units / total  of  loose cash + each sleeve's holdings + the reserve position
    //
    // fees become cash first (_collectBook), so a newcomer pays for their part of them. max0 and max1 are the slippage guard
    function deposit(uint8 book, uint256 units, uint256 max0, uint256 max1, address to)
        external
        lock
        returns (uint256 paid0, uint256 paid1)
    {
        if (units == 0) revert ZeroShares();
        if (books[book].units == 0) revert NotBootstrapped();
        bytes memory ret = manager.unlock(abi.encode(A_DEPOSIT, abi.encode(book, msg.sender, units, max0, max1)));
        (paid0, paid1) = abi.decode(ret, (uint256, uint256));
        unitsOf[book][to] += units;
        books[book].units += units;
        emit Deposit(book, to, units, paid0, paid1);
    }

    // exit is in kind, the mirror of deposit: units / total of the cash, a share of each sleeve's holdings and of the reserve,
    // sent as the two tokens. no oracle anywhere in it, so it works with the feed down, in every mode
    function exit(uint8 book, uint256 units, address to) external lock {
        if (units == 0 || units > unitsOf[book][msg.sender]) revert BadShares();
        uint256 total = books[book].units;
        unitsOf[book][msg.sender] -= units;
        books[book].units = total - units;
        manager.unlock(abi.encode(A_EXIT, abi.encode(book, to, units, total)));
        emit Exit(book, msg.sender, to, units);
    }

    // anyone can put a book's loose tokens back to work in its reserve
    // loose cash (fees collected, money sleeves gave back) goes into the reserve position so it earns again:
    //
    //   book cash ──> full range reserve
    //
    // anyone can call it, and it pays nothing
    function refill(uint8 book) external lock {
        _normal();
        if (books[book].units == 0) revert NotBootstrapped();
        manager.unlock(abi.encode(A_REFILL, abi.encode(book)));
    }

    function onUnlock(uint8 act, bytes calldata p) external returns (bytes memory) {
        if (act == A_BOOT) return _boot(p);
        if (act == A_DEPOSIT) return _deposit(p);
        if (act == A_EXIT) return _exit(p);
        return _refill(p);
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

    function _refill(bytes calldata p) internal returns (bytes memory) {
        uint8 book = abi.decode(p, (uint8));
        _collectBook(book);
        Book storage k = books[book];
        (, uint256 o0, uint256 o1) = _addReserve(book, k.cash0, k.cash1);
        k.cash0 -= o0;
        k.cash1 -= o1;
        emit Refilled(book, o0, o1);
        return "";
    }

    function _collectBook(uint8 book) internal {
        _collectReserve(book);
        Job memory j;
        _eachSleeve(book, _collectStep, j);
    }

    // you pay your fraction of everything the book has: loose cash, reserve, each sleeve's positions and idle.
    // rounds up, so the newcomer pays the dust
    function _deposit(bytes calldata p) internal returns (bytes memory) {
        (uint8 book, address payer, uint256 units, uint256 max0, uint256 max1) =
            abi.decode(p, (uint8, address, uint256, uint256, uint256));
        _collectBook(book); // fees become cash first, so the newcomer pays for their part of them
        Book storage k = books[book];
        Flow memory f = Flow(payer, units, k.units, 0, 0, 0, 0);
        _parked(book, f, true);
        f.cash0 = FullMath.mulDivRoundingUp(k.cash0, units, f.total);
        f.cash1 = FullMath.mulDivRoundingUp(k.cash1, units, f.total);

        Job memory j;
        j.flow = f; // the same struct, not a copy
        _eachSleeve(book, _depositSleeve, j);
        uint128 dl = FullMath.mulDivRoundingUp(k.reserveL, units, f.total).toUint128();
        if (dl != 0) {
            (BalanceDelta d, BalanceDelta fees) = _modify(RES_LO, RES_HI, int256(uint256(dl)), _rsalt(book));
            k.reserveL += dl;
            (int256 p0, int256 p1) = _principalDelta(d, fees);
            f.a0 += uint256(-p0);
            f.a1 += uint256(-p1);
        }
        k.cash0 += f.cash0;
        k.cash1 += f.cash1;
        uint256 pay0 = f.a0 + f.cash0;
        uint256 pay1 = f.a1 + f.cash1;
        if (pay0 > max0 || pay1 > max1) revert Slippage();
        _pull(C0, payer, pay0);
        _pull(C1, payer, pay1);
        return abi.encode(pay0, pay1);
    }

    function _depositSleeve(Sleeve storage s, Job memory j) internal {
        Flow memory f = j.flow;
        uint256 q0 = FullMath.mulDivRoundingUp(s.idle0, f.units, f.total);
        uint256 q1 = FullMath.mulDivRoundingUp(s.idle1, f.units, f.total);
        (uint256 in0, uint256 in1) = _resize(s, f.units, f.total, true);
        f.a0 += in0;
        f.a1 += in1;
        _rescale(s, f.total + f.units, f.total);
        s.idle0 += q0;
        s.idle1 += q1;
        f.a0 += q0;
        f.a1 += q1;
        Outside storage o = outside[s.id];
        if (o.shares != 0) {
            // in kind: you bring your fraction of the vault shares yourself. works when the vault takes no new money
            uint256 sh = FullMath.mulDivRoundingUp(o.shares, f.units, f.total);
            uint256 c0 = FullMath.mulDivRoundingUp(o.cost0, f.units, f.total);
            uint256 c1 = FullMath.mulDivRoundingUp(o.cost1, f.units, f.total);
            o.cost0 += c0;
            o.cost1 += c1;
            o.mark = FullMath.mulDiv(o.mark, o.shares + sh, o.shares);
            o.exp0 = (o.exp0 * int256(o.shares + sh)) / int256(o.shares);
            o.shares += sh;
            books[s.book].out0 += c0;
            books[s.book].out1 += c1;
            owed[o.vault] += sh;
            _pullShares(o.vault, f.who, sh);
        }
    }

    // shares left parked with a book, handed over in kind: coming in rounds up, going out rounds down. only the slots
    // it has something in are visited, one set bit at a time. usually none: one read
    function _parked(uint8 book, Flow memory f, bool coming) internal {
        for (uint256 bits = parkedBits[book]; bits != 0; bits &= bits - 1) {
            address v = receipts[BitMath.leastSignificantBit(bits)];
            if (coming) {
                uint256 in_ = FullMath.mulDivRoundingUp(parked[book][v], f.units, f.total);
                _park(book, v, in_);
                owed[v] += in_;
                _pullShares(v, f.who, in_);
            } else {
                uint256 out_ = FullMath.mulDiv(parked[book][v], f.units, f.total);
                if (out_ == 0) continue;
                _unpark(book, v, out_);
                owed[v] -= out_;
                _sendShares(v, f.who, out_);
            }
        }
    }

    // the mirror image, rounded down. works in any mode
    function _exit(bytes calldata p) internal returns (bytes memory) {
        (uint8 book, address to, uint256 units, uint256 total) = abi.decode(p, (uint8, address, uint256, uint256));
        _collectBook(book);
        Book storage k = books[book];
        Flow memory f = Flow(to, units, total, 0, 0, 0, 0);
        _parked(book, f, false);
        f.cash0 = FullMath.mulDiv(k.cash0, units, total);
        f.cash1 = FullMath.mulDiv(k.cash1, units, total);
        k.cash0 -= f.cash0;
        k.cash1 -= f.cash1;

        Job memory j;
        j.flow = f;
        _eachSleeve(book, _exitSleeve, j);
        uint128 cut = FullMath.mulDiv(k.reserveL, units, total).toUint128();
        if (cut != 0) {
            (uint256 r0, uint256 r1) = _reserveRemove(book, cut);
            f.a0 += r0;
            f.a1 += r1;
        }
        _flush(); // tokens are in the hook now
        _send(C0, to, f.a0 + f.cash0);
        _send(C1, to, f.a1 + f.cash1);
        return "";
    }

    function _exitSleeve(Sleeve storage s, Job memory j) internal {
        Flow memory f = j.flow;
        uint256 q0 = FullMath.mulDiv(s.idle0, f.units, f.total);
        uint256 q1 = FullMath.mulDiv(s.idle1, f.units, f.total);
        (uint256 got0, uint256 got1) = _resize(s, f.units, f.total, false);
        f.a0 += got0;
        f.a1 += got1;
        _rescale(s, f.total - f.units, f.total);
        s.idle0 -= q0;
        s.idle1 -= q1;
        f.a0 += q0;
        f.a1 += q1;
        Outside storage o = outside[s.id];
        if (o.shares != 0) {
            // the leaver gets their fraction of the SHARES. the vault is not asked for anything
            uint256 sh = FullMath.mulDiv(o.shares, f.units, f.total);
            if (sh == 0) return;
            uint256 c0 = FullMath.mulDiv(o.cost0, f.units, f.total);
            uint256 c1 = FullMath.mulDiv(o.cost1, f.units, f.total);
            o.cost0 -= c0;
            o.cost1 -= c1;
            o.mark = FullMath.mulDiv(o.mark, o.shares - sh, o.shares);
            o.exp0 = (o.exp0 * int256(o.shares - sh)) / int256(o.shares);
            o.shares -= sh;
            books[s.book].out0 -= c0;
            books[s.book].out1 -= c1;
            owed[o.vault] -= sh;
            _sendShares(o.vault, f.who, sh);
        }
    }
}
