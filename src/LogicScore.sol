// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";

import {CanaryBase} from "./CanaryBase.sol";
import {IRefOracle} from "./interfaces/IRefOracle.sol";
import {Score} from "./lib/Score.sol";
import {Wealth} from "./lib/Wealth.sol";
import "./lib/Types.sol";

interface IMarks {
    function refreshMarks(uint32 id, uint160 p) external;
    function openBench(uint160 p) external;
}

// scoring and everything that follows from it: poke, stop, close, the benchmark, fees.
// one yardstick for everybody: the reserve, a full range position, which is where a sleeve's money would otherwise be.
// a sleeve is paid and grows only for what it made above that, and never for more than it made
contract LogicScore is CanaryBase {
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

    // ================================================================ entry points

    // re-mark everything at the feed's price, pay the poker, score, open the next epoch
    //   not Frozen ──> due? (cooldown, backstop, fees waiting) ──> mark everything at the feed's price
    //              ──> unlock ──> _doPoke: collect, score, reopen
    function poke() external lock {
        (uint160 p, uint256 round, Mode m) = _syncMode();
        if (m == Mode.Frozen) return; // nothing safe to mark against
        if (!_due(p, round)) revert NotDue();
        _marks(0, p);
        manager.unlock(abi.encode(A_POKE, abi.encode(msg.sender, p, m != Mode.Normal)));
        lastPoke = block.timestamp;
        lastRound = round;
    }

    // a sleeve at or below -b this epoch gets scored now and sits out the rest of it
    function stop(uint32 id) external lock {
        _liveSleeve(id);
        uint160 p = _normal();
        _marks(id, p);
        manager.unlock(abi.encode(A_STOP, abi.encode(id, p)));
    }

    // fresh marks for scored outside positions. has to happen before the manager is unlocked
    function _marks(uint32 id, uint160 p) internal {
        IMarks(address(this)).refreshMarks(id, p);
    }

    // the curator leaves. works with no oracle, but whenever there IS a usable price the unfinished epoch is scored
    // first, so closing is not a way around a bad epoch or its clawback
    // only the manager. frozen means no price to mark against, so then it comes out without a score
    function close(uint32 id) external lock {
        if (_liveSleeve(id).curator != msg.sender) revert NotCurator();
        (uint160 p,, Mode m) = _syncMode();
        if (m != Mode.Frozen) _marks(id, p);
        manager.unlock(abi.encode(A_CLOSE, abi.encode(id, m == Mode.Frozen ? uint160(0) : p, m != Mode.Normal)));
    }

    function onUnlock(uint8 act, bytes calldata pl) external returns (bytes memory) {
        if (act == A_POKE) _doPoke(pl);
        else if (act == A_STOP) _doStop(pl);
        else _doClose(pl);
        return "";
    }

    // would a poke go through right now
    function pokeDue() external view returns (bool) {
        (uint160 p, uint256 round, Mode m,) = _evaluate();
        return m != Mode.Frozen && _due(p, round);
    }

    // fees waiting, as token1 value at a price
    function feesPending(uint160 p) external view returns (uint256) {
        return _feesPending(p);
    }

    function _due(uint160 p, uint256 round) internal view returns (bool) {
        uint256 last = lastPoke;
        if (last == 0 || block.timestamp >= last + POKE_BACKSTOP) return true;
        if (block.timestamp < last + POKE_COOLDOWN || round <= lastRound) return false;
        return _feesPending(p) >= POKE_GATE;
    }

    function _feesPending(uint160 p) internal view returns (uint256) {
        uint256 a0;
        uint256 a1;
        uint256 n = bookCount;
        for (uint8 b; b < n; ++b) {
            Book storage k = books[b];
            a0 += k.bank0;
            a1 += k.bank1;
            if (k.reserveL == 0) continue;
            (, uint256 l0, uint256 l1) = manager.getPositionInfo(_pid(), address(this), RES_LO, RES_HI, _rsalt(b));
            (uint256 f0, uint256 f1) = _feesSince(k.reserveL, RES_LO, RES_HI, l0, l1);
            a0 += f0;
            a1 += f1;
        }
        return _val(a0, a1, p) + _sumSleeves(ALL_BOOKS, _waitingOf, Look(p, 0, 0));
    }

    function _waitingOf(Sleeve storage s, Look memory x) private view returns (uint256) {
        Seen memory o = _walkRanges(s, 0, 0, true);
        return _val(o.fee0, o.fee1, x.p);
    }

    // ================================================================ poke

    // the hourly check, in order:
    //
    //   collect fees ──> pay the poker its cut ──> epoch++ ──> one yardstick (the reserve's return)
    //        ──> score EVERY sleeve ──> then reopen EVERY sleeve ──> open the next bench
    //
    // everybody is scored before anybody is reopened, so one sleeve's reopen cant change another's score
    function _doPoke(bytes calldata pl) internal {
        (address poker, uint160 p, bool noCredit) = abi.decode(pl, (address, uint160, bool));
        uint256 nb = bookCount;
        Job memory j;
        j.p = p;
        j.noCredit = noCredit;
        _eachSleeve(ALL_BOOKS, _collectStep, j);

        // collect each reserve, then the poker's cut of what the book earned since the last poke
        uint256 r0;
        uint256 r1;
        for (uint8 b; b < nb; ++b) {
            _collectReserve(b);
            Book storage k = books[b];
            uint256 q0 = (k.bank0 * POKE_REWARD_BPS) / 10_000;
            uint256 q1 = (k.bank1 * POKE_REWARD_BPS) / 10_000;
            if (q0 > k.cash0) q0 = k.cash0; // an exit may already have paid those fees out
            if (q1 > k.cash1) q1 = k.cash1;
            k.cash0 -= q0;
            k.cash1 -= q1;
            k.bank0 = 0;
            k.bank1 = 0;
            r0 += q0;
            r1 += q1;
        }

        epoch++;
        if (bench.sqrtR != 0) {
            (j.yard, j.full) = _benchReturn(p); // once, the same for everybody
            _eachSleeve(ALL_BOOKS, _scoreStep, j); // everybody is scored before anybody is reopened
        }
        _eachSleeve(ALL_BOOKS, _reopenStep, j);
        if (live.length == 0) bench.sqrtR = 0;
        else IMarks(address(this)).openBench(p); // in LogicSleeves

        _flush();
        _send(C0, poker, r0);
        _send(C1, poker, r1);
        emit Poked(epoch, poker);
    }

    function _scoreStep(Sleeve storage s, Job memory j) private {
        if (!s.fresh) _score(s, j.p, j.yard, j.full, j.noCredit);
    }

    // moving tokens inside a book does not change what it is worth, so each book is valued once
    function _reopenStep(Sleeve storage s, Job memory j) private {
        if (j.navs[s.book] == 0) j.navs[s.book] = _bookNav(s.book, j.p);
        _reopen(s, j.p, j.navs[s.book]);
    }

    function _doStop(bytes calldata pl) internal {
        (uint32 id, uint160 p) = abi.decode(pl, (uint32, uint160));
        Sleeve storage s = sleeves[id];
        if (s.fresh || bench.sqrtR == 0) revert NotDue();
        _collectSleeve(s);
        (int256 yard, int256 full) = _benchReturn(p);
        (int256 x,) = _excess(s, p, yard);
        if (x > -int256(B)) revert NotDue();
        _score(s, p, yard, full, false);
        _reopen(s, p, _bookNav(s.book, p));
        s.fresh = true;
        _flush();
        emit Stopped(id);
    }

    // a sleeve leaves:
    //
    //   score it once more (if it can be) ──> take every position out ──> idle money goes back to the book's cash
    //
    // then what it still owes comes out of its bond, in this order:
    //   1  debt left by a drawdown (the last rung of the fee clawback)
    //   2  a negative lifetime gap to the passive benchmark (cumG): the lease
    // what the bond can't cover is forgiven, but emitted, never hidden. money out in a vault stays with the book as
    // parked shares. whatever is left of the bond unlocks BOND_NOTICE later
    function _doClose(bytes calldata pl) internal {
        (uint32 id, uint160 p, bool noCredit) = abi.decode(pl, (uint32, uint160, bool));
        Sleeve storage s = sleeves[id];
        _collectSleeve(s);
        if (p != 0 && !s.fresh && bench.sqrtR != 0) {
            (int256 yard, int256 full) = _benchReturn(p);
            _score(s, p, yard, full, noCredit);
        } else if (p != 0 && s.cumG < s.peakG) _accrueFee(s, 0, p); // a clawback still waiting (vault shortfall)
        _unwind(s, 1, 1);
        books[s.book].cash0 += s.idle0;
        books[s.book].cash1 += s.idle1;
        s.idle0 = 0;
        s.idle1 = 0;
        s.credit0 = 0;
        s.credit1 = 0;
        if (s.debt != 0) {
            // last rung: what a drawdown left unrecovered comes out of the bond, and becomes the book's
            uint256 slash = s.debt < s.bond ? s.debt : s.bond;
            s.bond -= slash;
            bondTotal -= slash;
            books[s.book].cash1 += slash;
            emit BondSlashed(id, slash, s.debt - slash);
            s.debt = 0;
        }
        // the lease, settled at close. cumG is the dollars the sleeve is behind the passive benchmark over its whole
        // life. a curator who traded the book's money away pays for it out of the bond instead of walking off with it.
        // anything the bond cannot cover is forgiven and emitted, so the shortfall is never hidden.
        if (s.cumG < 0) {
            uint256 owed = uint256(-s.cumG);
            uint256 slash = owed < s.bond ? owed : s.bond;
            if (slash != 0) {
                s.bond -= slash;
                bondTotal -= slash;
                books[s.book].cash1 += slash;
            }
            emit LeaseSettled(id, owed, slash, owed - slash);
            s.cumG = 0;
        }
        Outside storage o = outside[id];
        if (o.shares != 0) {
            // closing never waits for a vault: the shares stay with the book. nobody will score how they turn out,
            // so the curator gives up every fee unit that hasnt vested
            _park(s.book, o.vault, o.shares);
            books[s.book].out0 -= o.cost0;
            books[s.book].out1 -= o.cost1;
            emit Parked(id, o.vault, o.shares);
            _burnUnvested(s, WAD);
            delete outside[id];
        }
        s.bondUnlock = block.timestamp + BOND_NOTICE;
        s.active = false;
        _dropLive(id);
        _flush();
        emit SleeveClosed(id);
    }

    function _dropLive(uint32 id) internal {
        _autoOff(id);
        uint256 pos = livePos[id];
        uint32 last = live[live.length - 1];
        live[pos - 1] = last;
        livePos[last] = pos;
        live.pop();
        delete livePos[id];
    }

    // ================================================================ score

    // what counts for this epoch, price moves taken out: the WORSE of
    //   h - yard   it beat the typical pool ranges
    //   h          and still made money. losing less than the pool earns nothing
    // v is the sleeves value now, handed back so the longer limit doesnt value it twice
    // what did it make ABOVE doing nothing?
    //
    //   h = its return, price move taken out        x = h - the reserve's return        x is never more than h
    //
    //   h = +3%, reserve +1%  ->  x = +2%
    //   h = -1%, reserve -4%  ->  x = 0     (beating a losing reserve while losing money earns nothing)
    function _excess(Sleeve storage s, uint160 p, int256 yard) internal view returns (int256 x, uint256 v) {
        (v,) = _sleeveValue(s, p);
        int256 h = Score.hedgedSegmentsSigned(s.v0, v, s.carry, s.token0Value, Score.priceRatio(p, s.mark));
        x = h - _yardFor(s, yard);
        // a gain only counts as far as it made money too. beating a losing reserve by doing nothing earns nothing
        int256 made = h > 0 ? h : int256(0);
        if (x > made) x = made;
    }

    // the longer limit. h takes price moves out, so it cant see a depositor left behind by the sleeve holding other
    // tokens than the pool. this can: real return against full range, summed over about BEHIND_WINDOW seconds. more
    // than BEHIND_PER_YEAR behind (for the time it covers) and there are no gains until its back. a fading sum, not a
    // sharp window, so any epoch length works and it costs two slots
    function _keepsUp(Sleeve storage s, uint256 v, int256 full) internal returns (bool) {
        uint256 dt = block.timestamp - bench.openedAt;
        uint256 den = BEHIND_WINDOW + dt;
        int256 ret = int256(FullMath.mulDiv(v, WAD, s.v0)) - int256(WAD);
        int256 sum = (s.lagSum * int256(BEHIND_WINDOW)) / int256(den) + ret - full;
        uint256 secs = FullMath.mulDiv(s.lagTime, BEHIND_WINDOW, den) + dt;
        s.lagSum = sum;
        s.lagTime = secs;
        if (BEHIND_PER_YEAR == type(uint256).max) return true;
        return sum >= -int256(FullMath.mulDiv(BEHIND_PER_YEAR, secs, 365 days));
    }

    // the reserve is the yardstick for money that could have been in the pool. money out and marked has its own: the
    // required return, already taken off in carry. held against the ranges it would "beat" them every time the market
    // moved, by sitting still
    function _yardFor(Sleeve storage s, int256 yard) internal view returns (int256) {
        uint256 away = outside[s.id].openShare;
        return away == 0 ? yard : (yard * int256(WAD - away)) / int256(WAD);
    }

    //   x > 0  ──> Wealth.step grows W (once it has kept up with the reserve over the longer window, _keepsUp)
    //   x <= 0 ──> _bad shrinks W, by the most that was in the pool, and by whatever runs gave away
    //   degraded, or money out that was not marked just now: gains don't count, losses do
    //   then the fee is worked out on what it earned (_accrueFee)
    function _score(Sleeve storage s, uint160 p, int256 yard, int256 full, bool noCredit) internal {
        int256 x;
        if (s.v0 != 0) {
            uint256 v;
            (x, v) = _excess(s, p, yard);
            // counted first, so this epoch is in what it gets judged on. losses always count
            if (!_keepsUp(s, v, full) && x > 0) x = 0;
        }
        // degraded: losses count, gains dont. same while money is out and was NOT marked just now: we cant see how it
        // is doing, and a curator sitting on a loss out there must not be earning in here meanwhile
        Outside storage o = outside[s.id];
        if ((noCredit || (o.shares != 0 && o.markedAt != uint40(block.timestamp))) && x > 0) x = 0;
        s.W = x > 0 ? Wealth.step(s.W, x, B, s.c, M_CAP) : _bad(s, x);
        emit EpochSettled(epoch, s.id, x, s.W, s.c);
        _accrueFee(s, x, p);
    }

    // anything but a gain. a bad score counts by the MOST that was in the pool, not just what was there at the open, and
    // money given away in runs counts in full, whichever is lower. also at exactly 0: trading money away while the
    // reserve loses even more must not be free. never higher than c alone would give
    function _bad(Sleeve storage s, int256 x) private view returns (uint256 w) {
        w = Wealth.step(s.W, x, B, s.peak > s.c ? s.peak : s.c, M_CAP);
        if (s.runLost == 0) return w;
        uint256 runs = Wealth.step(s.W, -int256(uint256(s.runLost)), B, WAD, M_CAP);
        if (runs < w) w = runs;
    }

    // start the sleeve's next epoch: shrink it to what it may hold now, then take the baseline. in this order:
    //
    //   1  positions over the stress cap   ──> back to idle
    //   2  holdings over the wealth cap    ──> back to the book (idle first, then positions)
    //   3  take the baseline               ──> v0, mark, carry = 0, the run counters reset
    //   4  fix c: how much of what wealth allows is really AT WORK. fixed now, before the epoch, so it can't be gamed
    //      at scoring time
    function _reopen(Sleeve storage s, uint160 p, uint256 nav) internal {
        s.credit0 = 0; // it was in last epoch's score, the tokens are the book's now
        s.credit1 = 0;

        // positions over the stress cap go back to idle. the cap depends on the shape of the positions, not their
        // size, and every shrink here is even, so it is worked out once
        (uint256 pv, uint256 pt0) = _principal(s, p);
        uint256 pcap = _positionCap(s, nav, p, pv, pt0);
        if (pv > pcap) {
            _unwind(s, pv - pcap, pv);
            (pv,) = _principal(s, p);
        }
        // and anything held over what wealth allows goes back to the book, idle first
        uint256 out = _sleeveOutside(s.id, p);
        uint256 held = pv + _val(s.idle0, s.idle1, p) + out; // only what is here can be sent back
        uint256 wcap = _wealthCap(s.W, out == 0 ? nav : nav + _bookOutside(s.book, p));
        if (held > wcap) {
            uint256 excess = held - wcap;
            uint256 idleV = _val(s.idle0, s.idle1, p);
            if (idleV < excess) {
                if (pv != 0) _unwind(s, excess - idleV >= pv ? pv : excess - idleV, pv);
                idleV = _val(s.idle0, s.idle1, p);
            }
            if (idleV != 0) {
                uint256 num = excess < idleV ? excess : idleV;
                uint256 q0 = FullMath.mulDiv(s.idle0, num, idleV);
                uint256 q1 = FullMath.mulDiv(s.idle1, num, idleV);
                s.idle0 -= q0;
                s.idle1 -= q1;
                books[s.book].cash0 += q0;
                books[s.book].cash1 += q1;
            }
        }

        uint256 v;
        uint256 t0;
        (v, t0, pv,) = _look(s, p);
        s.v0 = v;
        s.carry = 0;
        s.mark = p;
        _setExposure(s, p, t0);
        s.lossUsed = 0;
        s.runLost = 0;
        s.peak = 0;
        s.fresh = false;

        // c is fixed here, before the epoch: what is really at work over what wealth alone would allow
        uint256 inPool = pv < pcap ? pv : pcap;
        uint256 away = outside[s.id].mark;
        uint256 atWork = inPool + away; // marked money outside is at work too
        // of the money AT WORK, how much is outside. idle doesnt count on either side, same as in c
        outside[s.id].openShare = away == 0 ? 0 : FullMath.mulDiv(away, WAD, atWork);
        s.c = nav == 0 ? 0 : Score.executedFraction(FullMath.mulDiv(atWork, WAD, nav), W0, s.W);
    }

    // ================================================================ fees

    //   cumG ┤            ╭──╮     ╭──        a fee only when cumG makes a NEW high (peakG):
    //        │         ╭──╯  ╰─╮ ╭─╯          (cumG - peakG) * FEE_PHI, minted as units into an escrow that vests
    //        │     ╭───╯       ╰─╯            a fall from the high claws back the same share of what was paid:
    //        │  ╭──╯                          1 burn what has not vested   2 seize what was released
    //        └──────────────────────  time    3 whatever is left becomes debt, and is paid off first next time
    //
    // management fee on a high water mark of dollar excess, minted as units into a vesting escrow.
    // cumG is also the lease record: the dollars a sleeve is ahead of (or behind) the passive benchmark over its whole
    // life. it is kept even when fees are switched off, because close settles a negative cumG against the bond.
    function _accrueFee(Sleeve storage s, int256 x, uint160 p) internal {
        s.cumG += Score.dollarGain(s.v0, x);
        if (FEE_PHI == 0) return;
        Book storage k = books[s.book];
        if (s.cumG > s.peakG) {
            uint256 fee = FullMath.mulDiv(uint256(s.cumG - s.peakG), FEE_PHI, WAD);
            s.peakG = s.cumG;
            if (s.debt != 0) {
                uint256 pay = fee < s.debt ? fee : s.debt; // old debt comes off first
                s.debt -= pay;
                fee -= pay;
                emit FeeDebtPaid(s.id, pay);
            }
            uint256 nav = _bookNav(s.book, p);
            if (fee == 0 || k.units == 0 || nav <= fee) return;
            uint256 sh = FullMath.mulDiv(fee, k.units, nav - fee);
            if (sh == 0) return;
            _pushTranche(s.id, sh.toUint128());
            k.escrow += sh;
            k.units += sh;
            emit FeeCharged(s.id, fee, sh);
        } else if (s.cumG < s.peakG && s.peakG > 0) {
            uint256 frac = FullMath.mulDiv(uint256(s.peakG - s.cumG), WAD, uint256(s.peakG));
            if (frac > WAD) frac = WAD;
            s.peakG = s.cumG > 0 ? s.cumG : int256(0);
            _burnUnvested(s, frac); // 1. what has not vested
            _seize(s, frac, p); // 2. what was released and is still in the ledger. 3. the rest is debt
        }
    }

    function _pushTranche(uint32 id, uint128 sh) internal {
        Tranche[] storage t = tr[id];
        uint40 vest = uint40(block.timestamp + VEST_SECS);
        uint256 n = t.length;
        if (n > trHead[id] && uint256(t[n - 1].vestAt) + 1 days > vest) t[n - 1].sh += sh; // same day, one entry
        else t.push(Tranche(sh, vest));
    }

    function _burnUnvested(Sleeve storage s, uint256 frac) internal {
        Tranche[] storage t = tr[s.id];
        uint256 burned;
        // newest first, stop at the first vested one. vest dates only go up, so everything older is vested too. there
        // is at most one entry a day, so this is never more than VEST_SECS / 1 day + 1 entries, however long the
        // list is. walking it from the front grew for ever if the curator never claimed
        uint256 head = trHead[s.id];
        for (uint256 j = t.length; j > head; --j) {
            Tranche storage e = t[j - 1];
            if (e.vestAt <= block.timestamp) break;
            uint128 cut = uint128(FullMath.mulDiv(e.sh, frac, WAD));
            e.sh -= cut;
            burned += cut;
        }
        if (burned == 0) return;
        books[s.book].escrow -= burned;
        books[s.book].units -= burned;
        emit FeeClawed(s.id, burned);
    }

    function _seize(Sleeve storage s, uint256 frac, uint160 p) internal {
        uint256 owed = FullMath.mulDiv(s.feeOut, frac, WAD);
        if (owed == 0) return;
        s.feeOut -= owed;
        Book storage k = books[s.book];
        uint256 units = k.units;
        uint256 heldNow = unitsOf[s.book][s.curator];
        uint256 seized = owed < heldNow ? owed : heldNow;
        if (seized != 0) {
            unitsOf[s.book][s.curator] = heldNow - seized;
            k.units = units - seized;
            emit FeeSeized(s.id, seized);
        }
        uint256 rem = owed - seized;
        if (rem != 0 && units != 0) {
            uint256 value = FullMath.mulDiv(rem, _bookNav(s.book, p), units);
            s.debt += value;
            emit FeeDebt(s.id, value);
        }
    }
}
