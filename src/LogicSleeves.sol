// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "v4-core/libraries/TransientStateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";
import {Score} from "./lib/Score.sol";

import {CanaryBase} from "./CanaryBase.sol";
import {IRefOracle} from "./interfaces/IRefOracle.sol";
import {ICanaryStrategy} from "./interfaces/ICanaryStrategy.sol";
import "./lib/Types.sol";

// sleeves: open, fund, release, bonds, and the SESSION.
//
// a session is the only way a sleeve's money moves around the pool. the hook opens one, calls the sleeve's strategy,
// and the strategy does whatever it wants with two calls, lp and swap, reading inventory() in between. nothing about
// the steps is checked, only these:
//   every call: the pool is within SESSION_DEV of the reference
//   at the end: the manager owes us exactly what OUR calls produced, the sleeve spent only what it owns, what it
//   gave away this epoch is under the leak limit, and its positions fit the stress cap
contract LogicSleeves is CanaryBase {
    using StateLibrary for IPoolManager;

    using TransientStateLibrary for IPoolManager;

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

    function _mine(uint32 id) internal view returns (Sleeve storage s) {
        s = _liveSleeve(id);
        if (s.curator != msg.sender) revert NotCurator();
    }

    // ================================================================ lifecycle

    // a new sleeve with `value1` of token1 value, taken from the book's reserve into its idle. it has no positions
    // yet, its strategy puts them on in a session. it is scored from the next poke on
    function openSleeve(uint8 book, address strategy, uint256 value1, uint256 bond) external lock returns (uint32 id) {
        uint160 p = _normal();
        if (book >= bookCount || books[book].units == 0) revert NotBootstrapped();
        if (live.length >= MAX_LIVE) revert TooMany();
        if (bond < MIN_BOND) revert BondTooSmall();
        _pull(C1, msg.sender, bond);
        bondTotal += bond;
        id = ++nextId;
        Sleeve storage s = sleeves[id];
        s.curator = msg.sender;
        s.id = id;
        s.book = book;
        s.active = true;
        s.fresh = true;
        s.strategy = strategy;
        s.W = WAD;
        s.mark = p;
        s.bond = bond;
        live.push(id);
        emit SleeveOpened(id, book, msg.sender, strategy);
        manager.unlock(abi.encode(A_FUND, abi.encode(id, value1, p)));
    }

    // more capital from the reserve, into idle
    function fund(uint32 id, uint256 value1) external lock {
        _mine(id);
        uint160 p = _normal();
        manager.unlock(abi.encode(A_FUND, abi.encode(id, value1, p)));
    }

    // give idle capital back to the book. cannot take (almost) everything, that would wipe the epoch's result: close does that
    // and scores first
    function release(uint32 id, uint16 bps) external lock {
        Sleeve storage s = _mine(id);
        if (bps == 0 || bps > 10_000) revert BadRange();
        (uint160 p,, Mode m) = _syncMode();
        if (m == Mode.Frozen || p == 0) p = s.mark;
        (uint256 before,) = _sleeveValue(s, p);
        _mark(s, p);
        _idleToBook(s, (s.idle0 * bps) / 10_000, (s.idle1 * bps) / 10_000);
        (uint256 after_,) = _sleeveValue(s, p);
        if (!s.fresh && after_ * 100 < before) revert BadRange();
        _rebase(s, after_, before);
        _setExposure(s, p);
    }

    function _idleToBook(Sleeve storage s, uint256 a0, uint256 a1) internal {
        s.idle0 -= a0;
        s.idle1 -= a1;
        books[s.book].cash0 += a0;
        books[s.book].cash1 += a1;
    }

    // trigger 0 switches it off. otherwise a swap may run the sleeve once the pool has moved that many ticks since
    // the last run that worked, and the cooldown since the last try has passed
    function setAuto(uint32 id, int24 trigger, uint32 cooldown) external lock {
        _mine(id);
        if (trigger == 0) {
            _autoOff(id);
        } else {
            if (trigger < 0 || cooldown < AUTO_MIN_COOLDOWN) revert BadRange();
            (, int24 tick,,) = manager.getSlot0(_pid());
            _autoOn(id);
            autoRule[id] = AutoRule(trigger, tick, cooldown, 0);
        }
        emit AutoSet(id, trigger, cooldown);
    }

    function allowAuto(address strategy, bool allowed) external lock {
        if (msg.sender != admin) revert NotAdmin();
        autoAllowed[strategy] = allowed;
        emit AutoAllowed(strategy, allowed);
    }

    function setStrategy(uint32 id, address strategy) external lock {
        _mine(id).strategy = strategy;
    }

    function postBond(uint32 id, uint256 amount) external lock {
        Sleeve storage s = _mine(id);
        _pull(C1, msg.sender, amount);
        s.bond += amount;
        bondTotal += amount;
    }

    // after the sleeve is closed and the notice window is over
    function withdrawBond(uint32 id) external lock {
        Sleeve storage s = sleeves[id];
        if (s.curator != msg.sender) revert NotCurator();
        if (s.active || block.timestamp < s.bondUnlock) revert BondLocked();
        uint256 amt = s.bond;
        s.bond = 0;
        bondTotal -= amt;
        _send(C1, msg.sender, amt);
    }

    function _doFund(bytes calldata pl) internal {
        (uint32 id, uint256 value1, uint160 p) = abi.decode(pl, (uint32, uint256, uint160));
        Sleeve storage s = sleeves[id];
        _collectSleeve(s);
        (uint256 before,) = _sleeveValue(s, p);
        _mark(s, p);

        Book storage k = books[s.book];
        (uint256 resValue,) = Score.valueAtR(k.reserveL, sqrtMin, sqrtMax, p);
        if (value1 == 0 || value1 >= resValue) revert NoReserve();
        uint128 cut = FullMath.mulDiv(k.reserveL, value1, resValue).toUint128();
        (uint256 a0, uint256 a1) = _reserveRemove(s.book, cut);
        s.idle0 += a0;
        s.idle1 += a1;

        // what a sleeve may HOLD is wealth times w0 of its own book. money out in a vault still counts as held, or it
        // could lend, get funded again, lend again
        uint256 held = _holdings(s, p) + _sleeveOutside(id, p);
        uint256 cap = _wealthCap(s.W, _bookNav(s.book, p) + _bookOutside(s.book, p));
        if (held > cap) revert OverCap(held, cap);

        (uint256 after_,) = _sleeveValue(s, p);
        if (before == 0) {
            s.v0 = after_;
            s.carry = 0;
            s.lossUsed = 0;
            s.fresh = true; // nothing to score against yet
        } else {
            _rebase(s, after_, before);
        }
        _setExposure(s, p);
        _flush();
    }
}
