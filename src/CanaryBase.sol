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

    // what runs inside the manager's unlock
    uint8 internal constant A_BOOT = 0;

    uint8 internal constant A_DEPOSIT = 1;

    uint8 internal constant A_EXIT = 2;

    uint8 internal constant A_REFILL = 3;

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

    Mode public mode;

    uint256 public degradedSince;

    uint8 public bookCount;

    mapping(uint8 => Book) internal books;

    mapping(uint8 => mapping(address => uint256)) public unitsOf;

    uint32[] internal live; // ids of the open sleeves, at most MAX_LIVE

    mapping(uint32 => Sleeve) internal sleeves;

    // approved receipts sit in fixed slots, one bit each, so a free slot and "which ones has this book got parked"
    // are bit lookups. only retired when nobody is owed its shares, so shares stay reachable
    address[MAX_RECEIPTS] internal receipts;

    mapping(address => uint256) internal slotOf;

    mapping(address => uint256) public owed; // shares of a receipt owed to anyone: open sleeves and parked, all books

    mapping(uint32 => Outside) internal outside;

    mapping(uint8 => mapping(address => uint256)) public parked; // shares left to a book by closed sleeves

    mapping(uint8 => uint256) internal parkedBits; // slots a book has something parked in

    // ---- the open session. all transient
    bool transient locked;

    error NotAdmin();

    error TooMany();

    error BadRange();

    error NotNormal();

    error Locked();

    error ZeroShares();

    error BadShares();

    error NotBootstrapped();

    error AlreadyBootstrapped();

    error Slippage();

    error NoReserve();

    error TransferFailed();

    event Deposit(uint8 indexed book, address indexed to, uint256 units, uint256 paid0, uint256 paid1);

    event Exit(uint8 indexed book, address indexed owner, address to, uint256 units);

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
}
