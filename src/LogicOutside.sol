// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {BitMath} from "v4-core/libraries/BitMath.sol";

import {CanaryBase, IERC20Min} from "./CanaryBase.sol";
import {IRefOracle} from "./interfaces/IRefOracle.sol";
import {IVault, IPair, IExposure} from "./interfaces/IVault.sol";
import {Score} from "./lib/Score.sol";
import {Wealth} from "./lib/Wealth.sol";
import "./lib/Types.sol";

// money outside the pool. a sleeve holds SHARES of an approved receipt and nothing else about it is trusted:
//   kind 1 / 2  any ERC-4626 whose asset is token0 / token1
//   kind 3      a PAIR receipt: takes both pool tokens, gives both back. a wrapper like this is how another pool, a
//               borrowed position or anything else gets in. the hook neither knows nor cares what is inside
// shares in, shares out, tokens counted by balance. what shares are "worth" is never asked
contract LogicOutside is CanaryBase {
    constructor(IPoolManager m, Currency a, Currency b, uint24 f, int24 sp, IRefOracle o, address ad, Config memory c)
        CanaryBase(m, a, b, f, sp, o, ad, c)
    {}

    modifier lock() {
        if (locked) revert Locked();
        locked = true;
        _;
        locked = false;
    }

    // the curator, or the sleeve's own strategy contract: that is what lets a strategy move between the pool and the
    // outside by itself, e.g. redeemOutside, then run, then lend, all in one transaction of its own. NOT from inside
    // a session (everything is locked there), so never from an automatic run in a swap either
    function _owner(uint32 id) private view returns (Sleeve storage s) {
        s = _liveSleeve(id);
        if (s.curator != msg.sender && s.strategy != msg.sender) revert NotCurator();
    }

    // fee units that finished vesting move to the curator. ids are never reused, so these can only ever be theirs.
    // (lives here only because LogicScore ran out of room)
    function releaseVested(uint32 id) external lock returns (uint256 released) {
        Tranche[] storage t = tr[id];
        uint256 h = trHead[id];
        uint256 stop = h + MAX_RELEASE; // a long backlog is claimed in pieces, so it can never get too big to claim
        while (h < t.length && h < stop && t[h].vestAt <= block.timestamp) {
            released += t[h].sh;
            ++h;
        }
        trHead[id] = h;
        if (released == 0) return 0;
        Sleeve storage s = sleeves[id];
        books[s.book].escrow -= released;
        unitsOf[s.book][s.curator] += released;
        s.feeOut += released;
        emit FeeReleased(id, released);
    }

    // ---------------------------------------------------------------- SCORING money that is outside

    // admin, per receipt, only while nobody holds it. on: the position is marked by TRIAL REDEMPTION and scored like
    // the rest of the sleeve, so a hedge out there can count. reports: it says its own token0 exposure (a borrow has
    // to: the tokens it hands back dont show what it owes). hurdle: a yearly rate it has to beat before it counts
    // as skill, or parking money in anything that pays interest would grow wealth for nothing
    function setScoring(address vault, bool on, bool reports, uint16 hurdleBps) external lock {
        if (msg.sender != admin) revert NotAdmin();
        if (receiptSide[vault] == 0) revert BadRange();
        if (owed[vault] != 0) revert StillHeld();
        scoring[vault] = Scoring(on, reports, hurdleBps);
        emit ScoringSet(vault, on, reports, hurdleBps);
    }

    // only the hook itself: redeem for real, read what came back, then revert it all. nothing the receipt SAYS about
    // its value is used, only what it actually hands over
    function trialRedeem(address vault, uint256 shares) external {
        if (msg.sender != address(this)) revert NotCurator();
        (uint256 got0, uint256 got1) = _takeOut(vault, shares);
        revert Quote(got0, got1);
    }

    // only the hook itself, from poke / stop / close and BEFORE the manager is unlocked (a wrapper may need to unlock
    // it). id 0 = every open sleeve
    function refreshMarks(uint32 id, uint160 p) external {
        if (msg.sender != address(this)) revert NotCurator();
        if (id != 0) {
            _refresh(sleeves[id], p);
            return;
        }
        Job memory j;
        j.p = p;
        _eachSleeve(ALL_BOOKS, _refreshStep, j);
    }

    function _refreshStep(Sleeve storage s, Job memory j) private {
        _refresh(s, j.p);
    }

    function _refresh(Sleeve storage s, uint160 p) private {
        Outside storage o = outside[s.id];
        if (o.shares == 0 || !scoring[o.vault].on) return;
        _accrueHurdle(s, o);
        (bool ok, uint256 value, int256 exp0) = _quote(o.vault, o.shares, p);
        if (!ok) return; // cant be redeemed right now: it keeps the old mark and cant raise wealth
        _mark(s, p);
        _setMark(o, value, exp0);
        _setExposure(s, p);
    }

    function _setMark(Outside storage o, uint256 value, int256 exp0) private {
        o.mark = value;
        o.exp0 = exp0;
        o.markedAt = uint40(block.timestamp);
    }

    // value in token1 at the feed, and the token0 amount it moves with
    function _quote(address vault, uint256 shares, uint160 p) private returns (bool ok, uint256 value, int256 exp0) {
        // whoever pokes cant make the trial fail by sending too little gas
        if (gasleft() < QUOTE_GAS + QUOTE_GAS / 8) revert Overspent();
        int256 said;
        if (scoring[vault].reports) said = IExposure(vault).exposure(shares); // before the trial, on the real state
        try this.trialRedeem{gas: QUOTE_GAS}(vault, shares) {}
        catch (bytes memory why) {
            if (bytes4(why) != Quote.selector) return (false, 0, 0);
            uint256 got0;
            uint256 got1;
            assembly ("memory-safe") {
                got0 := mload(add(why, 36))
                got1 := mload(add(why, 68))
            }
            return (true, _val(got0, got1, p), scoring[vault].reports ? said : int256(got0));
        }
    }

    // the required return piles up as pnl that is already "explained", so it comes off the score
    function _accrueHurdle(Sleeve storage s, Outside storage o) private {
        if (o.mark != 0 && o.hurdleAt < block.timestamp) {
            uint256 due = (o.mark * scoring[o.vault].hurdleBps * (block.timestamp - o.hurdleAt)) / (10_000 * 365 days);
            s.carry += int256(due);
        }
        o.hurdleAt = uint40(block.timestamp);
    }

    // ---------------------------------------------------------------- money in and out

    // admin: approve a receipt, or stop new money going in. stays reachable while anyone is owed its shares.
    // THIS is the safety of the whole thing. approve only receipts whose shares move freely (a gate or a blacklist
    // on transfers would block exits) and review a pair wrapper like core code
    function allowReceipt(address vault, bool open) external lock {
        if (msg.sender != admin) revert NotAdmin();
        if (receiptSide[vault] == 0) {
            uint256 free = ~slotsUsed & ((1 << MAX_RECEIPTS) - 1);
            if (free == 0) revert TooMany();
            uint256 slot = BitMath.leastSignificantBit(free);
            receiptSide[vault] = _kindOf(vault);
            receipts[slot] = vault;
            slotOf[vault] = slot;
            slotsUsed |= 1 << slot;
        }
        lendOpen[vault] = open;
        emit ReceiptSet(vault, open);
    }

    // admin: take a receipt off the list so its slot can be used again (series expire). only when NOBODY is owed any
    // of its shares. we count what is owed, not our balance: anyone could send us a share to block this otherwise
    function retireReceipt(address vault) external lock {
        if (msg.sender != admin) revert NotAdmin();
        if (receiptSide[vault] == 0) revert BadRange();
        if (owed[vault] != 0) revert StillHeld();
        uint256 slot = slotOf[vault];
        delete receipts[slot];
        delete slotOf[vault];
        slotsUsed &= ~(1 << slot);
        delete receiptSide[vault];
        delete lendOpen[vault];
        delete scoring[vault];
        emit ReceiptSet(vault, false);
    }

    function _kindOf(address vault) private view returns (uint8) {
        try IVault(vault).asset() returns (address a) {
            if (a == Currency.unwrap(C0)) return 1;
            if (a == Currency.unwrap(C1)) return 2;
            revert BadRange();
        } catch {
            (address a, address b) = IPair(vault).pairTokens();
            if (a != Currency.unwrap(C0) || b != Currency.unwrap(C1)) revert BadRange();
            return 3;
        }
    }

    // put up to (max0, max1) of the sleeve's idle into a receipt. a 4626 takes exactly its one side. for the score
    // this is money LEAVING, like release: no gain, no loss
    function lend(uint32 id, address vault, uint256 max0, uint256 max1, uint256 minShares) external lock {
        Sleeve storage s = _owner(id);
        Outside storage o = outside[id];
        uint8 kind = receiptSide[vault];
        if (!lendOpen[vault] || (o.shares != 0 && o.vault != vault)) revert BadRange();
        if ((kind == 1 && max1 != 0) || (kind == 2 && max0 != 0) || max0 + max1 == 0) revert BadRange();
        if (max0 > s.idle0 || max1 > s.idle1) revert Overspent();
        uint160 p = _normal();
        bool scored = scoring[vault].on;
        if (scored) _accrueHurdle(s, o);
        (uint256 before,) = _sleeveValue(s, p);
        _mark(s, p);

        (uint256 spent0, uint256 spent1, uint256 shares) = _putIn(vault, kind, max0, max1);
        if (shares == 0 || shares < minShares) revert Slippage();
        s.idle0 -= spent0;
        s.idle1 -= spent1;

        o.vault = vault;
        o.shares += shares;
        o.cost0 += spent0;
        o.cost1 += spent1;
        owed[vault] += shares;
        books[s.book].out0 += spent0;
        books[s.book].out1 += spent1;

        if (scored) {
            // still the sleeve's money and still scored. what it cost to get in shows at once, as a loss
            (bool ok, uint256 value, int256 exp0) = _quote(vault, o.shares, p);
            if (!ok) revert BadRange(); // dont put money where it cant be marked from the start
            o.hurdleAt = uint40(block.timestamp);
            _setMark(o, value, exp0);
        } else {
            (uint256 after_,) = _sleeveValue(s, p);
            // like release: it cant move (almost) everything out, the score needs something left to measure
            if (after_ * 100 < before) revert BadRange();
            _rebase(s, after_, before);
        }
        _setExposure(s, p);
        _checkSize(s, id, p);
        emit Lent(id, vault, spent0, spent1, shares);
    }

    // trust the balances, not the receipt's return values
    function _putIn(address vault, uint8 kind, uint256 max0, uint256 max1)
        private
        returns (uint256 spent0, uint256 spent1, uint256 shares)
    {
        (uint256 had0, uint256 had1) = _cash();
        uint256 held = _balance(vault);
        if (max0 != 0) _approve(C0, vault, max0);
        if (max1 != 0) _approve(C1, vault, max1);
        if (kind == 3) IPair(vault).join(max0, max1, address(this));
        else IVault(vault).deposit(kind == 1 ? max0 : max1, address(this));
        if (max0 != 0) _approve(C0, vault, 0);
        if (max1 != 0) _approve(C1, vault, 0);
        (uint256 now0, uint256 now1) = _cash();
        spent0 = had0 - now0;
        spent1 = had1 - now1;
        shares = _balance(vault) - held;
        // it could only pull what was approved. a vault has to take all of it, a pair takes what fits its ratio
        if (spent0 > max0 || spent1 > max1) revert TransferFailed();
        if (kind != 3 && (spent0 != max0 || spent1 != max1)) revert TransferFailed();
    }

    // the sleeve is as big as before as far as its wealth goes (money out still counts), and a book has a limit on
    // money outside, measured against what it has IN HAND
    function _checkSize(Sleeve storage s, uint32 id, uint160 p) private view {
        uint256 nav = _bookNav(s.book, p);
        uint256 out = _bookOutside(s.book, p);
        uint256 most = FullMath.mulDiv(nav, OUTSIDE_SHARE, WAD);
        if (out > most) revert OverCap(out, most);
        uint256 size = _holdings(s, p) + _sleeveOutside(id, p);
        uint256 cap = _wealthCap(s.W, nav + out);
        if (size > cap) revert OverCap(size, cap);
    }

    // what coming home looks like. in a struct to keep the stack small
    struct Home {
        uint256 cost0;
        uint256 cost1;
        uint256 got0;
        uint256 got1;
        uint256 back0;
        uint256 back1;
        uint256 costValue;
        uint256 gotValue;
    }

    // bring money home, any mode. up to what it cost (valued at the feed, both tokens together) returns to the sleeve.
    // anything MORE is the book's: no score and no fee for it. anything LESS is charged right here
    function redeemOutside(uint32 id, uint256 shares) external lock {
        Sleeve storage s = _owner(id);
        Outside storage o = outside[id];
        if (shares == 0 || shares > o.shares) revert BadShares();
        (uint160 p,, Mode m) = _syncMode();
        if (m == Mode.Frozen || p == 0) p = s.mark;

        address vault = o.vault;
        Home memory h;
        h.cost0 = FullMath.mulDiv(o.cost0, shares, o.shares);
        h.cost1 = FullMath.mulDiv(o.cost1, shares, o.shares);
        bool scored = scoring[vault].on;
        uint256 markCut;
        int256 expCut;
        if (scored) {
            _accrueHurdle(s, o);
            markCut = FullMath.mulDiv(o.mark, shares, o.shares);
            expCut = (o.exp0 * int256(shares)) / int256(o.shares);
        }
        o.shares -= shares;
        o.cost0 -= h.cost0;
        o.cost1 -= h.cost1;
        owed[vault] -= shares;
        books[s.book].out0 -= h.cost0;
        books[s.book].out1 -= h.cost1;
        (h.got0, h.got1) = _takeOut(vault, shares);

        if (scored) {
            // marked money coming home: all of it is the sleeve's. the gap between the mark and what actually
            // arrived is ordinary pnl, scored at the next epoch like everything else
            _mark(s, p);
            o.mark -= markCut;
            o.exp0 -= expCut;
            s.idle0 += h.got0;
            s.idle1 += h.got1;
            _setExposure(s, p);
            emit Redeemed(id, shares, h.got0, h.got1);
            return;
        }

        h.costValue = _val(h.cost0, h.cost1, p);
        h.gotValue = _val(h.got0, h.got1, p);
        (h.back0, h.back1) = (h.got0, h.got1);
        if (h.gotValue > h.costValue) {
            h.back0 = FullMath.mulDiv(h.got0, h.costValue, h.gotValue);
            h.back1 = FullMath.mulDiv(h.got1, h.costValue, h.gotValue);
        }

        (uint256 before,) = _sleeveValue(s, p);
        _mark(s, p);
        s.idle0 += h.back0;
        s.idle1 += h.back1;
        books[s.book].cash0 += h.got0 - h.back0;
        books[s.book].cash1 += h.got1 - h.back1;
        (uint256 after_,) = _sleeveValue(s, p);
        _rebase(s, after_, before);
        _setExposure(s, p);
        if (h.gotValue < h.costValue) _chargeShortfall(s, h.costValue, h.costValue - h.gotValue, p);
        emit Redeemed(id, shares, h.got0, h.got1);
    }

    // a loss outside is its own bet, with its own weight: what went out, against what the sleeve's wealth let it hold.
    // it cant wait for an epoch: a sleeve with nothing in the pool has c = 0 there and would pay nothing, and a fresh
    // one isnt scored at all
    function _chargeShortfall(Sleeve storage s, uint256 lent, uint256 short_, uint160 p) private {
        uint256 nav = _bookNav(s.book, p) + _bookOutside(s.book, p);
        if (nav == 0) return;
        uint256 weight = Score.executedFraction(FullMath.mulDiv(lent, WAD, nav), W0, s.W);
        s.W = Wealth.step(s.W, -int256(FullMath.mulDiv(short_, WAD, lent)), B, weight, M_CAP);
        // and it comes off the fee record. the next scoring claws back for it
        s.cumG -= int256(short_);
    }

    // shares a closed sleeve left behind. anyone can bring them home to the book once they can be redeemed
    function redeemParked(uint8 book, address vault, uint256 shares) external lock {
        if (shares == 0 || shares > parked[book][vault]) revert BadShares();
        _unpark(book, vault, shares);
        owed[vault] -= shares;
        (uint256 got0, uint256 got1) = _takeOut(vault, shares);
        books[book].cash0 += got0;
        books[book].cash1 += got1;
    }

    // every kind redeems the same way. exactly the shares asked for must go, whatever comes back is what came back
    function _takeOut(address vault, uint256 shares) private returns (uint256 got0, uint256 got1) {
        (uint256 had0, uint256 had1) = _cash();
        uint256 held = _balance(vault);
        IVault(vault).redeem(shares, address(this), address(this));
        if (held - _balance(vault) != shares) revert TransferFailed();
        (uint256 now0, uint256 now1) = _cash();
        got0 = now0 - had0; // underflows (reverts) if redeeming somehow took our tokens
        got1 = now1 - had1;
    }

    function _cash() private view returns (uint256, uint256) {
        return (_balance(Currency.unwrap(C0)), _balance(Currency.unwrap(C1)));
    }

    function _balance(address token) private view returns (uint256) {
        return IERC20Min(token).balanceOf(address(this));
    }

    // tokens like usdt return nothing, and want 0 before a new allowance (we always leave it at 0)
    function _approve(Currency c, address spender, uint256 a) private {
        (bool ok, bytes memory r) = Currency.unwrap(c).call(abi.encodeWithSignature("approve(address,uint256)", spender, a));
        if (!ok || (r.length != 0 && !abi.decode(r, (bool)))) revert TransferFailed();
    }
}
