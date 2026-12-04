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
import {Margin} from "./lib/Margin.sol";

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
//
//   anyone ──run(id)──> hook ──unlock──> manager
//                                           │
//     start: pool within SESSION_DEV of the feed? take a margin sample, mark the sleeve
//        │
//        ├── strategy.onSession()      free to call lp() and swap(), reading inventory() in between.
//        │                             nothing else can touch the pool for this sleeve
//        │
//     end:  our books match our own calls? spent only its idle money? leak under the limit? positions under the stress cap?
//           any "no" reverts the whole session, as if it never ran
contract LogicSleeves is CanaryBase {
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;
    using SafeCast for uint256;

    constructor(IPoolManager m, Currency a, Currency b, uint24 f, int24 sp, IRefOracle o, address ad, Config memory c)
        CanaryBase(m, a, b, f, sp, o, ad, c)
    {}

    // ---- the margin window. see src/lib/Margin.sol: one packed sample per bar, the pool's own fee growth and tick.
    // nothing here is fitted and nothing is reported by anyone: if this says the pool cannot pay, the hook has no
    // opinion to offer about which strategy might.
    uint256[8] internal mRing; // Margin.WINDOW: solc wants the literal, not a library constant, for an array length
    uint64 internal mHead; // index of the newest sample
    uint64 internal mCount; // live samples, saturating at the window
    uint64 internal mAt; // when the newest sample was taken
    uint256 internal mG0;
    uint256 internal mG1;

    // a reading needs at least this many bars. two samples is one bar, and one bar of a pool is mostly noise
    uint256 internal constant MIN_BARS = 4;

    error TooVolatile(uint256 s2, uint256 max);
    error NoMargin(uint256 bars, uint256 need);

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

    // ================================================================ the margin

    // take a sample if a bar has gone by since the last one. free to call and anyone may: a pool's history is not
    // the hook's property. a run does it too, so a venue that gets used keeps its window fresh without a keeper.
    function observe() external lock {
        _sample();
    }

    function _sample() internal {
        if (GATE_S2 == 0) return;
        uint256 t = block.timestamp;
        if (mAt != 0 && t < uint256(mAt) + MARGIN_BAR) return;
        (uint160 sqrtP, int24 tick,,) = manager.getSlot0(_pid());
        if (sqrtP == 0) return; // not initialised: nothing to measure yet
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(_pid());
        // the first sample carries no fee: there is no interval behind it to charge one to
        uint256 fee = mCount == 0 ? 0 : Margin.feeNorm(g0 - mG0, g1 - mG1, sqrtP);
        uint256 idx = mCount == 0 ? 0 : (uint256(mHead) + 1) % Margin.WINDOW;
        mRing[idx] = Margin.pack(tick, fee);
        mHead = uint64(idx);
        if (mCount < Margin.WINDOW) ++mCount;
        mG0 = g0;
        mG1 = g1;
        mAt = uint64(t);
    }

    // s^2 for the window, in WAD, and how many bars it is built from. a window with no fee in it reads as
    // unpayable, not as free: no fees is the strongest possible "this pool cannot pay you"
    function marginS2() public view returns (uint256 s2, uint256 bars) {
        bars = mCount;
        uint256 f = Margin.feeSum(mRing, mHead, mCount);
        s2 = f == 0 ? type(uint256).max : Margin.s2(Margin.tickVariance(mRing, mHead, mCount), f);
    }

    // the admission rule. no reading is not permission: a pool the hook has never watched is a pool it does not
    // know can pay, so it waits for MIN_BARS rather than guessing
    //
    //   swaps, runs and observe() ──> one sample per bar ──> the ring ──> marginS2() ──> checked when a sleeve opens
    //
    //   fewer than MIN_BARS bars   ──> NoMargin       (not enough history to say)
    //   s^2 above GATE_S2          ──> TooVolatile    (the pool's fees can't pay for the risk)
    function _requireMargin() internal view {
        if (GATE_S2 == 0) return;
        (uint256 s2, uint256 bars) = marginS2();
        if (bars < MIN_BARS) revert NoMargin(bars, MIN_BARS);
        if (s2 > GATE_S2) revert TooVolatile(s2, GATE_S2);
    }

    // ================================================================ lifecycle

    // a new sleeve with `value1` of token1 value, taken from the book's reserve into its idle. it has no positions
    // yet, its strategy puts them on in a session. it is scored from the next poke on
    // opening a slot:
    //
    //   curator ──── bond ────────────────> the hook, held apart (it covers what the strategy loses)
    //   the book's reserve ── value1 ─────> the new sleeve's idle money
    //
    // W starts at 1, so what it may hold is w0 * 1 = 1% of the book. fresh = true: it sits out until the next poke
    function openSleeve(uint8 book, address strategy, uint256 value1, uint256 bond) external lock returns (uint32 id) {
        uint160 p = _normal();
        if (book >= bookCount || books[book].units == 0) revert NotBootstrapped();
        if (live.length >= MAX_LIVE) revert TooMany();
        if (bond < MIN_BOND) revert BondTooSmall();
        _requireMargin();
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
        livePos[id] = live.length;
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
    //
    //   sleeve idle ──bps / 10_000──> the book's cash       only idle money, its positions stay where they are
    //
    // then _rebase, so money leaving is never a gain or a loss. it can't leave the sleeve under 1% of what it was
    function release(uint32 id, uint16 bps) external lock {
        Sleeve storage s = _mine(id);
        if (bps == 0 || bps > 10_000) revert BadRange();
        (uint160 p,, Mode m) = _syncMode();
        if (m == Mode.Frozen || p == 0) p = s.mark;
        (uint256 before,) = _sleeveValue(s, p);
        _mark(s, p);
        uint256 back0 = (s.idle0 * bps) / 10_000;
        uint256 back1 = (s.idle1 * bps) / 10_000;
        _idleToBook(s, back0, back1);
        (uint256 after_, uint256 t0) = _sleeveValue(s, p);
        if (!s.fresh && after_ * 100 < before) revert BadRange();
        _rebase(s, after_, before);
        _setExposure(s, p, t0);
        emit Released(id, bps, back0, back1);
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
        Sleeve storage s = _mine(id);
        emit StrategySet(id, s.strategy, strategy);
        s.strategy = strategy;
    }

    function postBond(uint32 id, uint256 amount) external lock {
        Sleeve storage s = _mine(id);
        _pull(C1, msg.sender, amount);
        s.bond += amount;
        bondTotal += amount;
        emit BondPosted(id, amount, s.bond);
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
        emit BondWithdrawn(id, amt);
    }

    // when the feed is not good anyone can pull a sleeve's positions back into its idle. needs no price
    function deleverage(uint32 id) external lock {
        _liveSleeve(id);
        (uint160 p,, Mode m) = _syncMode();
        if (m == Mode.Normal) revert NotDue();
        manager.unlock(abi.encode(A_DELEVERAGE, abi.encode(id, p)));
    }

    // ================================================================ opening the yardstick (full range, from here)
    // belongs to scoring. lives here because LogicScore ran out of room. only the hook itself calls it, from poke,
    // with the manager unlocked

    function openBench(uint160 p) external {
        if (msg.sender != address(this)) revert NotManager();
        bench.sqrtR = p;
        bench.openedAt = uint40(block.timestamp);
        (bench.g0, bench.g1) = manager.getFeeGrowthGlobals(_pid());
    }

    // ================================================================ the session

    // anyone can start one. the strategy gets the caller and decides whether to do anything for them
    //   run(id) ──> the fund must be in Normal mode (_normal, else NotNormal) ──> unlock the manager ──> _session
    function run(uint32 id, bytes calldata data) external lock {
        if (_liveSleeve(id).strategy == address(0)) revert BadRange();
        uint160 p = _normal();
        manager.unlock(abi.encode(A_SESSION, abi.encode(id, msg.sender, data, p)));
    }

    // the same session, started from inside a swap. only reachable by the hook's own gas capped delegatecall in
    // afterSwap (its not on the router), so a revert anywhere in here undoes just the run.
    // the manager is open and belongs to the swapper right now: we must leave it exactly as we found it
    function autoRun(uint32 id, address swapper) external lock {
        if (msg.sender != address(manager)) revert NotManager();
        if (_liveSleeve(id).strategy == address(0)) revert BadRange();
        uint256 open_ = manager.getNonzeroDeltaCount();
        int256 d0 = manager.currencyDelta(swapper, C0);
        int256 d1 = manager.currencyDelta(swapper, C1);
        _session(id, address(this), "", _normal());
        _flush();
        // nothing new owed by or to anyone, nothing added to the swapper's account (a gift would break their
        // settlement too), and no half finished payment left behind
        if (
            manager.getNonzeroDeltaCount() != open_ || manager.currencyDelta(swapper, C0) != d0
                || manager.currencyDelta(swapper, C1) != d1 || !manager.getSyncedCurrency().isAddressZero()
        ) revert Untidy();
    }

    // lp() and swap() are the only two doors into the pool, and both come through here. the caller must be the strategy
    // the hook is running right now, and the pool must still be near the feed. every call adds to sNet (principal that
    // moved) and sFee (fees collected), and _endSession checks those totals against what the manager says we owe
    function _gate() internal view returns (Sleeve storage s) {
        if (operator == address(0) || msg.sender != operator) revert NoSession();
        if (_poolDev(sRef) > SESSION_DEV) revert Deviation();
        return sleeves[openId];
    }

    // add (dL > 0), remove (dL < 0) or just collect (dL = 0) on [lo, hi]. returns the principal moved, + is to us
    function lp(int24 lo, int24 hi, int256 dL) external returns (int256 got0, int256 got1) {
        Sleeve storage s = _gate();
        if (dL > 0) sRisked = true;
        uint256 f0;
        uint256 f1;
        (got0, got1, f0, f1) = _changeRange(s, lo, hi, dL);
        sNet0 += got0;
        sNet1 += got1;
        sFee0 += int256(f0);
        sFee1 += int256(f1);
    }

    function swap(bool zeroForOne, int256 amountSpecified, uint160 priceLimit)
        external
        returns (int256 got0, int256 got1)
    {
        _gate();
        sRisked = true;
        BalanceDelta d = manager.swap(_key(), IPoolManager.SwapParams(zeroForOne, amountSpecified, priceLimit), "");
        got0 = d.amount0();
        got1 = d.amount1();
        sNet0 += got0;
        sNet1 += got1;
        if (_poolDev(sRef) > SESSION_DEV) revert Deviation();
    }

    // ================================================================ inside the unlock

    function onUnlock(uint8 act, bytes calldata p) external returns (bytes memory) {
        if (act == A_SESSION) {
            (uint32 id, address caller, bytes memory data, uint160 ref) =
                abi.decode(p, (uint32, address, bytes, uint160));
            _session(id, caller, data, ref);
        }
        else if (act == A_FUND) _doFund(p);
        else _doDeleverage(p);
        return "";
    }

    // funding a sleeve: cut a slice off the book's reserve and make it the sleeve's idle money
    //
    //   reserve position (full range) ──cut──> sleeve idle      cut = reserveL * value1 / what the reserve is worth
    //
    // then the cap: what it holds (positions + idle + money out in vaults) must fit w0 * W of the book.
    // a first funding sets the baseline it is scored against. a top-up rebases it, so new money is never a gain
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
        emit Funded(id, value1, a0, a1);

        // what a sleeve may HOLD is wealth times w0 of its own book. money out in a vault still counts as held, or it
        // could lend, get funded again, lend again
        uint256 held = _holdings(s, p) + _sleeveOutside(id, p);
        uint256 cap = _wealthCap(s.W, _bookNav(s.book, p) + _bookOutside(s.book, p));
        if (held > cap) revert OverCap(held, cap);

        (uint256 after_, uint256 t0) = _sleeveValue(s, p);
        if (before == 0) {
            s.v0 = after_;
            s.carry = 0;
            s.lossUsed = 0;
            s.fresh = true; // nothing to score against yet
        } else {
            _rebase(s, after_, before);
        }
        _setExposure(s, p, t0);
        _flush();
    }

    // the order matters: look at the sleeve BEFORE, let the strategy act, then check what changed (_endSession).
    // operator is set only while the strategy runs, and that is the only time lp() and swap() answer to anyone
    function _session(uint32 id, address caller, bytes memory data, uint160 p) internal {
        if (_poolDev(p) > SESSION_DEV) revert Deviation();
        _sample();
        Sleeve storage s = sleeves[id];
        (uint256 before,) = _sleeveValue(s, p);
        _mark(s, p);

        sRef = p;
        openId = id;
        sNet0 = 0;
        sNet1 = 0;
        sFee0 = 0;
        sFee1 = 0;
        sRisked = false;
        operator = s.strategy;
        ICanaryStrategy(s.strategy).onSession(id, caller, data);
        operator = address(0);
        openId = 0;

        uint256 after_ = _endSession(s, p, before);
        emit Session(id, caller, before, after_);
    }

    // the end of a session. five gates, in this order, and any one reverts the whole session:
    //
    //   ForeignDelta  what the manager owes us must be what OUR calls moved, to the wei
    //   Overspent     idle money plus this session's net can't go below zero
    //   Deviation     the pool is still near the feed
    //   Leaked        what it has given away this epoch stays under LEAK of its baseline v0
    //   OverCap       its positions fit the stress cap
    function _endSession(Sleeve storage s, uint160 p, uint256 before) internal returns (uint256 after_) {
        // anyone can pay INTO our account with the manager (settleFor). money like that is not the sleeve's doing,
        // so the books must match what our own calls moved, to the wei
        if (
            manager.currencyDelta(address(this), C0) != sNet0 + sFee0
                || manager.currencyDelta(address(this), C1) != sNet1 + sFee1
        ) revert ForeignDelta();

        // the one spending rule
        int256 i0 = int256(s.idle0) + sNet0;
        int256 i1 = int256(s.idle1) + sNet1;
        if (i0 < 0 || i1 < 0) revert Overspent();
        s.idle0 = uint256(i0);
        s.idle1 = uint256(i1);
        _flush();

        if (_poolDev(p) > SESSION_DEV) revert Deviation();
        uint256 t0;
        uint256 pv;
        uint256 pt0;
        (after_, t0, pv, pt0) = _look(s, p); // everything below comes from this one look
        uint256 lost = after_ < before ? before - after_ : 0;
        if (lost != 0) {
            // one budget per epoch, shared by every session
            uint256 used = s.lossUsed + lost;
            uint256 limit = FullMath.mulDiv(s.v0, LEAK, WAD);
            if (used > limit) revert Leaked(used, limit);
            s.lossUsed = used;
        }
        uint256 nav = _bookNav(s.book, p, s.id, pv);
        uint256 cap = _positionCap(s, nav, p, pv, pt0);
        if (pv > cap) revert OverCap(pv, cap);
        _tallyRun(s, nav, pv, lost);
        _setExposure(s, p, t0);
    }

    // remember what a bad score will need, and hold the book to what it may lose to runs in a day.
    // the daily budget is a bucket that refills with time:
    //
    //   used = (used - RUN_LOSS_PER_DAY * time since the last run / 1 day) + this run's loss, as a share of the book
    //   used > RUN_LOSS_PER_DAY  ──> RunLossLimit
    function _tallyRun(Sleeve storage s, uint256 nav, uint256 pv, uint256 lost) private {
        uint256 allowed = _wealthCap(s.W, nav);
        if (allowed != 0) {
            uint256 inPool = pv >= allowed ? WAD : FullMath.mulDiv(pv, WAD, allowed);
            if (inPool > s.peak) s.peak = uint64(inPool);
        }
        if (lost == 0) return;
        if (allowed != 0) {
            uint256 sum = s.runLost + FullMath.mulDivRoundingUp(lost, WAD, allowed);
            s.runLost = uint64(sum > WAD ? WAD : sum);
        }
        if (RUN_LOSS_PER_DAY == type(uint256).max || nav == 0) return;
        RunSpend storage b = runSpend[s.book];
        uint256 back = FullMath.mulDiv(RUN_LOSS_PER_DAY, block.timestamp - b.at, 1 days);
        uint256 used = (b.used > back ? b.used - back : 0) + FullMath.mulDivRoundingUp(lost, WAD, nav);
        // a run that only took positions out is counted but never refused: getting out has to work
        if (sRisked && used > RUN_LOSS_PER_DAY) revert RunLossLimit(used, RUN_LOSS_PER_DAY);
        b.used = used > type(uint192).max ? type(uint192).max : uint192(used);
        b.at = uint64(block.timestamp);
    }

    function _doDeleverage(bytes calldata pl) internal {
        (uint32 id, uint160 p) = abi.decode(pl, (uint32, uint160));
        Sleeve storage s = sleeves[id];
        if (s.ranges.length == 0) revert NotActive();
        if (p == 0) p = s.mark;
        _collectSleeve(s);
        _mark(s, p);
        _unwind(s, 1, 1);
        _setExposure(s, p);
        _flush();
        emit Deleveraged(id);
    }
}
