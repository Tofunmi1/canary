// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "v4-core/libraries/TransientStateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";
import {FixedPoint128} from "v4-core/libraries/FixedPoint128.sol";

import {ICanaryTypes} from "./interfaces/ICanaryHook.sol";
import {IRefOracle} from "./interfaces/IRefOracle.sol";
import {Score} from "./lib/Score.sol";
import {Modes} from "./lib/Modes.sol";
import "./lib/Types.sol";

interface IERC20Min {
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function transfer(address to, uint256 amount) external returns (bool);
    function balanceOf(address who) external view returns (uint256);
}

// state + shared maths. the hook and its three modules inherit this, the modules run by delegatecall, so all four
// see one storage and address(this) is always the hook. the split exists only because of the 24kb limit
abstract contract CanaryBase is ICanaryTypes {
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;
    using SafeCast for uint256;

    uint256 internal constant WAD = 1e18;
    uint128 internal constant UNIT_L = 1e24; // size of the virtual benchmark positions, only ratios matter
    uint256 internal constant Q96 = 1 << 96;
    bytes32 internal constant BENCH_SALT = keccak256("canary.bench");

    // what runs inside the manager's unlock
    uint8 internal constant A_BOOT = 0;
    uint8 internal constant A_DEPOSIT = 1;
    uint8 internal constant A_EXIT = 2;
    uint8 internal constant A_REFILL = 3;
    uint8 internal constant A_FUND = 4;
    uint8 internal constant A_CLOSE = 5;
    uint8 internal constant A_SESSION = 6;
    uint8 internal constant A_DELEVERAGE = 7;
    uint8 internal constant A_POKE = 8;
    uint8 internal constant A_STOP = 9;

    IPoolManager public immutable manager;
    IRefOracle public immutable oracle;
    address public immutable admin;
    uint256 internal immutable W0;
    uint256 internal immutable M_CAP;
    uint256 internal immutable B;
    uint256 internal immutable STRESS_SHARE;
    uint256 internal immutable SQ_UP;
    uint256 internal immutable SQ_DN;
    uint256 internal immutable MAX_AGE;
    uint256 internal immutable TAU;
    uint256 internal immutable FREEZE_AFTER;
    uint256 internal immutable MIN_BOND;
    uint256 internal immutable LEAK;
    uint256 internal immutable BOND_NOTICE;
    uint256 internal immutable POKE_GATE;
    uint256 internal immutable POKE_BACKSTOP;
    uint256 internal immutable POKE_COOLDOWN;
    uint256 internal immutable POKE_REWARD_BPS;
    uint256 internal immutable FEE_PHI;
    uint256 internal immutable VEST_SECS;
    uint256 internal immutable SESSION_DEV;
    uint24 internal immutable BASE_FEE;
    uint24 internal immutable CAP_FEE;
    uint256 internal immutable ALPHA;
    int24 internal immutable BAND0;
    int24 internal immutable BAND1;
    int24 internal immutable BAND2;
    Currency internal immutable C0;
    Currency internal immutable C1;
    uint24 internal immutable FEE_FLAG;
    int24 internal immutable SPACING;
    uint160 internal immutable sqrtMin;
    uint160 internal immutable sqrtMax;
    int24 internal immutable RES_LO; // reserve = full range
    int24 internal immutable RES_HI;

    // ---- storage

    PoolId internal pidS;
    address internal selfHook;
    Mode public mode;
    uint256 public degradedSince;
    uint256 public epoch;
    uint256 public lastPoke;
    uint256 public lastRound;

    uint8 public bookCount;
    mapping(uint8 => Book) internal books;
    mapping(uint8 => mapping(address => uint256)) public unitsOf;

    uint32 public nextId;
    uint32[] internal live; // ids of the open sleeves, at most MAX_LIVE
    mapping(uint32 => Sleeve) internal sleeves;
    mapping(uint32 => Tranche[]) internal tr;
    mapping(uint32 => uint256) internal trHead;
    uint256 public bondTotal;

    // automatic runs: a swap triggers the same session run() would
    mapping(uint32 => AutoRule) public autoRule;
    // only these strategies may run inside somebody elses swap. there the manager is already open, so a strategy
    // can reach it directly. the checks around the run catch the obvious damage, review has to catch the rest
    mapping(address => bool) public autoAllowed;
    // sleeves with a rule on, in no order. a swap looks at ONE of them, picked by the block number, so it costs the
    // same with one or five. empty = one sload for all of this
    uint32[] internal autoIds;
    mapping(uint32 => uint256) internal autoPos; // index in autoIds, plus one

    function _autoOn(uint32 id) internal {
        if (autoPos[id] != 0) return;
        autoIds.push(id);
        autoPos[id] = autoIds.length;
    }

    function _autoOff(uint32 id) internal {
        uint256 pos = autoPos[id];
        if (pos == 0) return;
        uint32 last = autoIds[autoIds.length - 1];
        autoIds[pos - 1] = last;
        autoPos[last] = pos;
        autoIds.pop();
        delete autoPos[id];
        delete autoRule[id];
    }

    uint256 internal constant AUTO_GAS = 900_000; // the most a run may use
    uint256 internal constant AUTO_SPARE = 120_000; // left over so the swap itself can always finish
    uint32 internal constant AUTO_MIN_COOLDOWN = 60;

    // outside receipts (see LogicOutside). their SHARES are what a sleeve holds, so a leaver can always be handed
    // their part, whether or not the other side can pay right now. that only holds if the shares can be transferred
    // freely: the admin must not approve a receipt that can gate or freeze transfers
    mapping(address => uint8) public receiptSide; // 0 never approved, 1 / 2 vault of token0 / token1, 3 pair
    mapping(address => bool) public lendOpen; // new money allowed in. getting out never depends on this
    // approved receipts sit in fixed slots, one bit each, so a free slot and "which ones has this book got parked"
    // are bit lookups. only retired when nobody is owed its shares, so shares stay reachable
    address[MAX_RECEIPTS] internal receipts;
    mapping(address => uint256) internal slotOf;
    uint256 internal slotsUsed;
    mapping(address => uint256) public owed; // shares of a receipt owed to anyone: open sleeves and parked, all books
    mapping(address => Scoring) public scoring;
    mapping(uint32 => Outside) internal outside;
    mapping(uint8 => mapping(address => uint256)) public parked; // shares left to a book by closed sleeves
    mapping(uint8 => uint256) internal parkedBits; // slots a book has something parked in

    Bench internal bench;
    mapping(bytes32 => bool) internal keptRange; // ranges that hold a 1 wei position so their fee growth stays readable

    bool public feeLive;
    uint256 public liveAt;
    uint128 internal _shadowVol; // one slot, a swap pays one sstore
    uint128 internal _shadowExtra;

    // ---- the open session. all transient
    bool transient locked;
    address transient operator; // who may call lp/swap right now
    uint32 transient openId;
    int256 transient sNet0; // principal our own primitives moved
    int256 transient sNet1;
    int256 transient sFee0; // fees they pulled out on the way
    int256 transient sFee1;
    uint160 transient sRef; // reference price the session is held to

    error NotManager();
    error NotAdmin();
    error Untidy(); // an automatic run left the manager different from how it found it
    error NotCurator();
    error TooMany();
    error BadRange();
    error NotNormal();
    error NoDonations();
    error Locked();
    error NoSession();
    error InSession();
    error ForeignDelta();
    error Overspent();
    error Deviation();
    error OverCap(uint256 value, uint256 allowed);
    error ZeroShares();
    error BadShares();
    error NotBootstrapped();
    error AlreadyBootstrapped();
    error Slippage();
    error NotActive();
    error BondTooSmall();
    error BondLocked();
    error Leaked(uint256 used, uint256 limit);
    error NotDue();
    error NoReserve();
    error TransferFailed();
    error StillHeld(); // a receipt with shares still owed to someone cant be retired
    error Quote(uint256 got0, uint256 got1); // how a trial redemption hands its result back
    event ScoringSet(address indexed vault, bool on, bool reports, uint16 hurdleBps);

    event Deposit(uint8 indexed book, address indexed to, uint256 units, uint256 paid0, uint256 paid1);
    event Exit(uint8 indexed book, address indexed owner, address to, uint256 units);
    event SleeveOpened(uint32 indexed id, uint8 indexed book, address indexed curator, address strategy);
    event SleeveClosed(uint32 indexed id);
    event Session(uint32 indexed id, address indexed caller, uint256 valueBefore, uint256 valueAfter);
    event Stopped(uint32 indexed id);
    event Deleveraged(uint32 indexed id);
    event Poked(uint256 indexed epoch, address indexed by);
    event FeeCharged(uint32 indexed id, uint256 feeValue, uint256 feeUnits);
    event FeeClawed(uint32 indexed id, uint256 unitsBurned);
    event FeeReleased(uint32 indexed id, uint256 units);
    event FeeSeized(uint32 indexed id, uint256 units);
    event FeeDebt(uint32 indexed id, uint256 value);
    event FeeDebtPaid(uint32 indexed id, uint256 value);
    event BondSlashed(uint32 indexed id, uint256 slashed, uint256 forgiven);
    event FeeMode(bool live);
    event AutoSet(uint32 indexed id, int24 trigger, uint32 cooldown);
    event AutoAllowed(address indexed strategy, bool allowed);
    event AutoRan(uint32 indexed id, bool ok);
    event ReceiptSet(address indexed vault, bool open);
    event Lent(uint32 indexed id, address indexed vault, uint256 spent0, uint256 spent1, uint256 shares);
    event Redeemed(uint32 indexed id, uint256 shares, uint256 got0, uint256 got1);
    event Parked(uint32 indexed id, address indexed vault, uint256 shares);

    constructor(IPoolManager manager_, Currency c0, Currency c1, uint24 fee, int24 spacing, IRefOracle oracle_, address admin_, Config memory cfg) {
        manager = manager_;
        C0 = c0;
        C1 = c1;
        FEE_FLAG = fee;
        SPACING = spacing;
        oracle = oracle_;
        admin = admin_;
        W0 = cfg.w0;
        M_CAP = cfg.mCap;
        B = cfg.b;
        STRESS_SHARE = cfg.stressShare;
        SQ_UP = cfg.sqUp;
        SQ_DN = cfg.sqDn;
        MAX_AGE = cfg.maxAge;
        TAU = cfg.tau;
        FREEZE_AFTER = cfg.freezeAfter;
        MIN_BOND = cfg.minBond;
        LEAK = cfg.leak;
        BOND_NOTICE = cfg.bondNotice;
        POKE_GATE = cfg.pokeGate;
        POKE_BACKSTOP = cfg.pokeBackstop;
        POKE_COOLDOWN = cfg.pokeCooldown;
        POKE_REWARD_BPS = cfg.pokeRewardBps;
        FEE_PHI = cfg.feePhi;
        VEST_SECS = cfg.vestSecs;
        SESSION_DEV = cfg.sessionDev;
        BASE_FEE = cfg.baseFee;
        CAP_FEE = cfg.capFee;
        ALPHA = cfg.alpha;
        BAND0 = cfg.band0;
        BAND1 = cfg.band1;
        BAND2 = cfg.band2;
        RES_LO = TickMath.minUsableTick(spacing);
        RES_HI = TickMath.maxUsableTick(spacing);
        sqrtMin = TickMath.getSqrtPriceAtTick(TickMath.minUsableTick(spacing));
        sqrtMax = TickMath.getSqrtPriceAtTick(TickMath.maxUsableTick(spacing));
    }

    // ---- pool plumbing

    function _key() internal view returns (PoolKey memory) {
        return PoolKey(C0, C1, FEE_FLAG, SPACING, IHooks(address(this)));
    }

    function _pid() internal view returns (PoolId) {
        return pidS;
    }

    function _modify(int24 lo, int24 hi, int256 dl, bytes32 salt) internal returns (BalanceDelta d, BalanceDelta fees) {
        return manager.modifyLiquidity(_key(), IPoolManager.ModifyLiquidityParams(lo, hi, dl, salt), "");
    }

    function _rsalt(uint8 book) internal pure returns (bytes32) {
        return bytes32(uint256(1 << 64) + book);
    }

    function _ssalt(uint32 id) internal pure returns (bytes32) {
        return bytes32(uint256(id) + 1);
    }

    // THE fee route. whatever a position earned goes to the cash of the book that owns it, and into the poke reward
    // pile. a sleeve also remembers it as credit so the fees stay in its score
    function _routeFees(uint8 book, BalanceDelta fees) internal returns (uint256 f0, uint256 f1) {
        f0 = uint128(fees.amount0());
        f1 = uint128(fees.amount1());
        if (f0 == 0 && f1 == 0) return (0, 0);
        Book storage k = books[book];
        k.cash0 += f0;
        k.cash1 += f1;
        k.bank0 += f0;
        k.bank1 += f1;
    }

    // principal part of a position move, as signed amounts (+ = we receive)
    function _principalDelta(BalanceDelta d, BalanceDelta fees) internal pure returns (int256 a0, int256 a1) {
        a0 = int256(d.amount0()) - fees.amount0();
        a1 = int256(d.amount1()) - fees.amount1();
    }

    // THE settle. every action moves positions and updates ledgers, then this squares up with the manager once
    function _flush() internal {
        _flushOne(C0);
        _flushOne(C1);
    }

    function _flushOne(Currency c) private {
        int256 d = manager.currencyDelta(address(this), c);
        if (d > 0) {
            manager.take(c, address(this), uint256(d));
        } else if (d < 0) {
            manager.sync(c);
            _send(c, address(manager), uint256(-d));
            manager.settle();
        }
    }

    function _send(Currency c, address to, uint256 a) internal {
        if (a == 0) return;
        (bool ok, bytes memory r) = Currency.unwrap(c).call(abi.encodeCall(IERC20Min.transfer, (to, a)));
        // some tokens return nothing at all
        if (!ok || (r.length != 0 && !abi.decode(r, (bool)))) revert TransferFailed();
    }

    function _pull(Currency c, address from, uint256 a) internal {
        if (a == 0) return;
        (bool ok, bytes memory r) =
            Currency.unwrap(c).call(abi.encodeCall(IERC20Min.transferFrom, (from, address(this), a)));
        if (!ok || (r.length != 0 && !abi.decode(r, (bool)))) revert TransferFailed();
    }

    // take liquidity worth at least (need0, need1) out of a book's reserve. returns what came out
    function _reserveRemove(uint8 book, uint128 cut) internal returns (uint256 a0, uint256 a1) {
        Book storage k = books[book];
        if (cut == 0) return (0, 0);
        if (cut > k.reserveL) revert NoReserve();
        (BalanceDelta d, BalanceDelta fees) = _modify(RES_LO, RES_HI, -int256(uint256(cut)), _rsalt(book));
        k.reserveL -= cut;
        _routeFees(book, fees);
        (int256 p0, int256 p1) = _principalDelta(d, fees);
        return (uint256(p0), uint256(p1));
    }

    function _collectReserve(uint8 book) internal {
        if (books[book].reserveL == 0) return;
        (, BalanceDelta fees) = _modify(RES_LO, RES_HI, 0, _rsalt(book));
        _routeFees(book, fees);
    }

    function _collectSleeve(Sleeve storage s) internal {
        uint256 n = s.ranges.length;
        for (uint256 i; i < n; ++i) {
            Range memory r = s.ranges[i];
            (, BalanceDelta fees) = _modify(r.lo, r.hi, 0, _ssalt(s.id));
            (uint256 f0, uint256 f1) = _routeFees(s.book, fees);
            s.credit0 += f0;
            s.credit1 += f1;
        }
    }

    // change one range of a sleeve, keeping its range list. returns the principal moved
    function _changeRange(Sleeve storage s, int24 lo, int24 hi, int256 dl)
        internal
        returns (int256 p0, int256 p1, uint256 f0, uint256 f1)
    {
        (BalanceDelta d, BalanceDelta fees) = _modify(lo, hi, dl, _ssalt(s.id));
        (f0, f1) = _routeFees(s.book, fees);
        s.credit0 += f0;
        s.credit1 += f1;
        (p0, p1) = _principalDelta(d, fees);
        uint256 n = s.ranges.length;
        for (uint256 i; i < n; ++i) {
            Range storage r = s.ranges[i];
            if (r.lo != lo || r.hi != hi) continue;
            r.L = dl >= 0 ? r.L + uint256(dl).toUint128() : r.L - uint256(-dl).toUint128();
            if (r.L == 0) {
                s.ranges[i] = s.ranges[n - 1];
                s.ranges.pop();
            }
            return (p0, p1, f0, f1);
        }
        if (dl <= 0) return (p0, p1, f0, f1); // a poke of nothing. the manager already rejects empty ones
        if (n >= MAX_RANGES) revert TooMany();
        s.ranges.push(Range(lo, hi, uint256(dl).toUint128()));
    }

    // positions out, tokens into the sleeve's idle. num/den of every range
    function _unwind(Sleeve storage s, uint256 num, uint256 den) internal {
        for (uint256 i = s.ranges.length; i > 0; --i) {
            Range memory r = s.ranges[i - 1];
            uint128 cut = FullMath.mulDiv(r.L, num, den).toUint128();
            if (cut == 0) continue;
            (int256 p0, int256 p1,,) = _changeRange(s, r.lo, r.hi, -int256(uint256(cut)));
            s.idle0 += uint256(p0);
            s.idle1 += uint256(p1);
        }
    }

    // ---- valuation, always at the reference price

    function _val(uint256 a0, uint256 a1, uint160 p) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, p, Q96), p, Q96) + a1;
    }

    function _rangeValue(uint128 L, int24 lo, int24 hi, uint160 p) internal pure returns (uint256 v, uint256 t0) {
        return Score.valueAtR(L, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), p);
    }

    // positions only, no fees and no idle
    function _principal(Sleeve storage s, uint160 p) internal view returns (uint256 v, uint256 t0) {
        uint256 n = s.ranges.length;
        for (uint256 i; i < n; ++i) {
            Range memory r = s.ranges[i];
            (uint256 vi, uint256 ti) = _rangeValue(r.L, r.lo, r.hi, p);
            v += vi;
            t0 += ti;
        }
    }

    function _feesSince(uint128 L, int24 lo, int24 hi, uint256 g0, uint256 g1) internal view returns (uint256, uint256) {
        (uint256 in0, uint256 in1) = manager.getFeeGrowthInside(_pid(), lo, hi);
        uint256 d0;
        uint256 d1;
        unchecked {
            d0 = in0 - g0; // fee growth wraps by design
            d1 = in1 - g1;
        }
        return (FullMath.mulDiv(d0, L, FixedPoint128.Q128), FullMath.mulDiv(d1, L, FixedPoint128.Q128));
    }

    // everything the score looks at: positions + their uncollected fees + credit + idle. also its token0 part
    function _sleeveValue(Sleeve storage s, uint160 p) internal view returns (uint256 v, uint256 t0) {
        (v, t0) = _principal(s, p);
        uint256 a0 = s.credit0 + s.idle0;
        uint256 a1 = s.credit1 + s.idle1;
        uint256 n = s.ranges.length;
        for (uint256 i; i < n; ++i) {
            Range memory r = s.ranges[i];
            (, uint256 last0, uint256 last1) = manager.getPositionInfo(_pid(), address(this), r.lo, r.hi, _ssalt(s.id));
            (uint256 f0, uint256 f1) = _feesSince(r.L, r.lo, r.hi, last0, last1);
            a0 += f0;
            a1 += f1;
        }
        uint256 x = _val(a0, 0, p);
        // a scored outside position is part of the sleeve, at its last mark (0 for everything else)
        return (v + x + a1 + outside[s.id].mark, t0 + x);
    }

    // what the sleeve holds that belongs to it right now (credit already sits in book cash, so it is not counted)
    function _holdings(Sleeve storage s, uint160 p) internal view returns (uint256) {
        (uint256 v,) = _principal(s, p);
        return v + _val(s.idle0, s.idle1, p);
    }

    function _bookNav(uint8 book, uint160 p) internal view returns (uint256 nav) {
        Book storage k = books[book];
        nav = _val(k.cash0, k.cash1, p);
        if (k.reserveL != 0) {
            (uint256 rv,) = Score.valueAtR(k.reserveL, sqrtMin, sqrtMax, p);
            nav += rv;
        }
        uint256 n = live.length;
        for (uint256 i; i < n; ++i) {
            Sleeve storage s = sleeves[live[i]];
            if (s.book == book) nav += _holdings(s, p);
        }
    }

    // ---- score baseline. these two are the only places it changes

    // book the exposure pnl so far at price p, then remember the exposure the sleeve has from here on
    function _mark(Sleeve storage s, uint160 p) internal {
        s.carry += Score.exposurePnlSigned(s.token0Value, Score.priceRatio(p, s.mark));
        s.mark = p;
    }

    function _setExposure(Sleeve storage s, uint160 p) internal {
        (, uint256 t0) = _sleeveValue(s, p);
        int256 e = outside[s.id].exp0; // negative for a short or a borrow, which is what lets a hedge net out
        int256 ev = e >= 0 ? int256(_val(uint256(e), 0, p)) : -int256(_val(uint256(-e), 0, p));
        s.token0Value = int256(t0) + ev;
    }

    // money moved in or out. scale the baseline by num/den so the return so far does not change: flows are never a
    // gain or a loss. this one is for fund/release/shrink, where num/den = value after / value before and the fee
    // credit already earned stays as it is
    function _rebase(Sleeve storage s, uint256 num, uint256 den) internal {
        if (num == den || den == 0) return;
        s.v0 = FullMath.mulDiv(s.v0, num, den);
        s.lossUsed = FullMath.mulDiv(s.lossUsed, num, den);
        s.carry = _scaleInt(s.carry, num, den);
        s.token0Value = _scaleInt(s.token0Value, num, den);
    }

    // deposit and exit take the same fraction of EVERYTHING, the credit included
    function _rescale(Sleeve storage s, uint256 num, uint256 den) internal {
        if (num == den || den == 0) return;
        _rebase(s, num, den);
        s.credit0 = FullMath.mulDiv(s.credit0, num, den);
        s.credit1 = FullMath.mulDiv(s.credit1, num, den);
    }

    function _scaleInt(int256 a, uint256 num, uint256 den) private pure returns (int256) {
        return a >= 0 ? int256(FullMath.mulDiv(uint256(a), num, den)) : -int256(FullMath.mulDiv(uint256(-a), num, den));
    }

    // ---- stress cap, relative to the sleeve's own book

    // what wealth alone allows it to hold: w0 * W of the book
    function _wealthCap(uint256 w, uint256 nav) internal view returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(W0, w, WAD), nav, WAD);
    }

    // ---- money out in vaults, always at COST

    function _sleeveOutside(uint32 id, uint160 p) internal view returns (uint256) {
        Outside storage o = outside[id];
        return o.shares == 0 ? 0 : _val(o.cost0, o.cost1, p);
    }

    // what a book's open sleeves have out. NOT part of _bookNav: caps treat it as if it might all be gone
    function _bookOutside(uint8 book, uint160 p) internal view returns (uint256) {
        return _val(books[book].out0, books[book].out1, p);
    }

    function _park(uint8 book, address vault, uint256 sh) internal {
        parked[book][vault] += sh;
        parkedBits[book] |= 1 << slotOf[vault];
    }

    function _unpark(uint8 book, address vault, uint256 sh) internal {
        if ((parked[book][vault] -= sh) == 0) parkedBits[book] &= ~(1 << slotOf[vault]);
    }

    // vault shares are ordinary tokens to us
    function _sendShares(address vault, address to, uint256 a) internal {
        _send(Currency.wrap(vault), to, a);
    }

    function _pullShares(address vault, address from, uint256 a) internal {
        _pull(Currency.wrap(vault), from, a);
    }

    // positions are additionally held to stressShare of the book lost in the gap
    function _positionCap(Sleeve storage s, uint256 nav, uint160 p) internal view returns (uint256 cap) {
        cap = _wealthCap(s.W, nav);
        uint256 loss = _gapLoss(s, p);
        if (loss != 0) {
            uint256 c = FullMath.mulDiv(FullMath.mulDiv(nav, STRESS_SHARE, WAD), WAD, loss);
            if (c < cap) cap = c;
        }
    }

    // worst hedged shortfall of the positions against full range if the price gaps either way, as a WAD fraction
    function _gapLoss(Sleeve storage s, uint160 p) internal view returns (uint256 worst) {
        (uint256 v, uint256 t0) = _principal(s, p);
        if (v == 0) return 0;
        (uint256 tv, uint256 tt0) = Score.valueAtR(UNIT_L, sqrtMin, sqrtMax, p);
        uint256 d = Score.delta(v, t0);
        uint256 td = Score.delta(tv, tt0);
        for (uint256 k; k < 2; ++k) {
            uint160 g = _gap(p, k == 0 ? SQ_UP : SQ_DN);
            uint256 ratio = Score.priceRatio(g, p);
            (uint256 vg,) = _principal(s, g);
            (uint256 tvg,) = Score.valueAtR(UNIT_L, sqrtMin, sqrtMax, g);
            int256 short_ = Score.hedged(tv, td, tvg, ratio) - Score.hedged(v, d, vg, ratio);
            if (short_ > 0 && uint256(short_) > worst) worst = uint256(short_);
        }
    }

    function _gap(uint160 p, uint256 sq) internal pure returns (uint160) {
        uint256 g = FullMath.mulDiv(p, sq, WAD);
        return g > TickMath.MAX_SQRT_PRICE
            ? TickMath.MAX_SQRT_PRICE
            : (g < TickMath.MIN_SQRT_PRICE ? TickMath.MIN_SQRT_PRICE : uint160(g));
    }

    // ---- the benchmark: the AVERAGE of full range and the bands, return since this epoch opened. same as putting a
    // quarter on each when the epoch opens, so it is something you could really have held, picked beforehand.
    // (it used to be the best of the four picked afterwards. nothing could beat that, see research/YARDSTICK_LAB.md)

    function _benchReturn(uint160 p) internal view returns (int256) {
        int256 sum;
        uint160 open_ = bench.sqrtR;
        uint256 ratio = Score.priceRatio(p, open_);
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(_pid());
        uint256 d0;
        uint256 d1;
        unchecked {
            d0 = g0 - bench.g0;
            d1 = g1 - bench.g1;
        }
        {
            (uint256 v0, uint256 t0) = Score.valueAtR(UNIT_L, sqrtMin, sqrtMax, open_);
            (uint256 v1,) = Score.valueAtR(UNIT_L, sqrtMin, sqrtMax, p);
            v1 += _val(FullMath.mulDiv(d0, UNIT_L, FixedPoint128.Q128), FullMath.mulDiv(d1, UNIT_L, FixedPoint128.Q128), p);
            sum = Score.hedged(v0, Score.delta(v0, t0), v1, ratio);
        }
        for (uint256 i; i < BANDS; ++i) {
            Band storage b = bench.bands[i];
            (int24 lo, int24 hi) = (b.lo, b.hi);
            (uint256 v0, uint256 t0) = _rangeValue(UNIT_L, lo, hi, open_);
            (uint256 v1,) = _rangeValue(UNIT_L, lo, hi, p);
            (uint256 f0, uint256 f1) = _feesSince(UNIT_L, lo, hi, b.g0, b.g1);
            sum += Score.hedged(v0, Score.delta(v0, t0), v1 + _val(f0, f1, p), ratio);
        }
        return sum / int256(BANDS + 1);
    }

    // ---- oracle + mode

    function _read() internal view returns (uint160 sqrtR, uint256 updatedAt, uint256 age, bool bad) {
        address o = address(oracle);
        bytes4 sel = IRefOracle.latest.selector;
        uint256 p;
        uint256 t;
        bool ok;
        assembly ("memory-safe") {
            mstore(0x00, sel)
            ok := staticcall(gas(), o, 0x00, 0x04, 0x00, 0x40)
            ok := and(ok, iszero(lt(returndatasize(), 0x40)))
            if ok {
                p := mload(0x00)
                t := mload(0x20)
            }
        }
        if (!ok || p == 0 || p >> 160 != 0 || t == 0 || t > block.timestamp) return (0, 0, 0, true);
        return (uint160(p), t, block.timestamp - t, false);
    }

    function _poolDev(uint160 p) internal view returns (uint256) {
        (uint160 spot,,,) = manager.getSlot0(_pid());
        uint256 ratio = Score.priceRatio(spot, p);
        return ratio > WAD ? ratio - WAD : WAD - ratio;
    }

    function _evaluate() internal view returns (uint160 p, uint256 round, Mode m, uint256 since) {
        (uint160 q, uint256 t, uint256 age, bool bad) = _read();
        uint256 dev;
        if (!bad) dev = _poolDev(q);
        (m, since) = Modes.evaluate(mode, age, dev, bad, degradedSince, block.timestamp, Modes.Params(MAX_AGE, TAU, FREEZE_AFTER));
        p = q;
        round = t;
    }

    function _syncMode() internal returns (uint160 p, uint256 round, Mode m) {
        uint256 since;
        (p, round, m, since) = _evaluate();
        if (m != mode) {
            mode = m;
            emit ModeChanged(m);
        }
        if (since != degradedSince) degradedSince = since;
    }

    function _normal() internal returns (uint160 p) {
        Mode m;
        (p,, m) = _syncMode();
        if (m != Mode.Normal) revert NotNormal();
    }

    function _liveSleeve(uint32 id) internal view returns (Sleeve storage s) {
        s = sleeves[id];
        if (!s.active) revert NotActive();
    }
}
