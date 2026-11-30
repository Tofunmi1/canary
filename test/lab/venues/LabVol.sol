// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "v4-core/libraries/TransientStateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {LabTok, LabFeed} from "../base/LabTok.sol";
import {LabMath} from "../base/LabMath.sol";
import {LabVenue} from "./LabVenue.sol";

// BORROWED LIQUIDITY, the long volatility side (what panoptic / gammaswap sell). you borrow "L over [lo, hi]":
// you get the tokens that position holds now, and later owe whatever it holds THEN, plus the fees it would have
// earned times a premium multiplier. a position's value curves the wrong way for its owner, so owing it pays when
// price moves a lot and costs premium when it doesnt.
// the lender is synthetic: it doesnt take depth out of the pool, which slightly flatters nobody but isnt exact
contract LabVol is LabVenue {
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    struct Loan {
        int24 lo;
        int24 hi;
        uint128 L;
        uint256 g0; // fee growth inside when taken
        uint256 g1;
    }

    uint256 public constant MIN_EQUITY_BPS = 1000; // of the debt, to borrow or withdraw
    uint256 public constant LIQ_EQUITY_BPS = 300;
    // two guards, without them you could shove the pool, borrow a huge amount at the shoved price and keep the gap
    uint256 public constant MAX_SHARE_BPS = 2500; // all loans together, of the pool liquidity in range
    uint256 public constant MAX_OFF_BPS = 60; // pool may be this far from the true price when you borrow or repay
    uint128 private constant KEEP = 1000; // dust that keeps a range's fee growth readable

    IPoolManager public immutable manager;
    PoolKey internal key;
    uint256 public premiumBps = 12_000; // 1.2x the would-be fees

    uint256[2] public bal; // your account here: collateral and whatever you borrowed
    Loan[] public loans;
    uint128 public lentL;

    error TooMuch();
    error PoolOffMarket();
    mapping(bytes32 => bool) private kept;

    constructor(LabFeed f, LabTok a, LabTok b, IPoolManager m) LabVenue(f, a, b) {
        manager = m;
    }

    function setKey(PoolKey calldata k) external onlyLab {
        key = k;
    }

    function configure(uint256 premium) external onlyLab {
        premiumBps = premium;
    }

    function deposit(bool is0, uint256 a) external onlyAccount {
        _pull(is0, a);
        bal[is0 ? 0 : 1] += a;
    }

    function withdraw(bool is0, uint256 a) external onlyAccount {
        bal[is0 ? 0 : 1] -= a;
        _healthy();
        _push(is0, a);
    }

    function borrow(int24 lo, int24 hi, uint128 L) external onlyAccount returns (uint256 id) {
        uint160 p = _fairSpot();
        lentL += L;
        if (lentL > (uint256(manager.getLiquidity(key.toId())) * MAX_SHARE_BPS) / 10_000) revert TooMuch();
        _ensureKept(lo, hi);
        (uint256 a0, uint256 a1) = LabMath.amountsAt(p, lo, hi, L);
        (uint256 g0, uint256 g1) = manager.getFeeGrowthInside(key.toId(), lo, hi);
        bal[0] += a0;
        bal[1] += a1;
        id = loans.length;
        loans.push(Loan(lo, hi, L, g0, g1));
        _healthy();
    }

    // what it takes to close loan `id` right now: the tokens the range holds at the pool price, plus premium
    function owed(uint256 id) public view returns (uint256 a0, uint256 a1) {
        (uint160 p,,,) = manager.getSlot0(key.toId());
        return _owedAt(loans[id], p);
    }

    // paid out of your account here. deposit first if one side is short. moves the last loan into slot id
    function repay(uint256 id) external onlyAccount {
        _fairSpot();
        (uint256 a0, uint256 a1) = owed(id);
        lentL -= loans[id].L;
        bal[0] -= a0;
        bal[1] -= a1;
        loans[id] = loans[loans.length - 1];
        loans.pop();
    }

    function loanCount() external view returns (uint256) {
        return loans.length;
    }

    function _debtValue() private view returns (uint256 v) {
        uint160 f = feed.truth();
        for (uint256 i; i < loans.length; ++i) {
            (uint256 a0, uint256 a1) = _owedAt(loans[i], f);
            v += _v(a0, a1);
        }
    }

    function equity() external view onlyLab returns (int256) {
        return _equity();
    }

    function _equity() private view returns (int256) {
        return int256(_v(bal[0], bal[1])) - int256(_debtValue());
    }

    function _fairSpot() private view returns (uint160 p) {
        (p,,,) = manager.getSlot0(key.toId());
        uint256 a = uint256(p) * p;
        uint256 b = uint256(feed.truth()) * feed.truth();
        if (((a > b ? a - b : b - a) * 10_000) / b > MAX_OFF_BPS) revert PoolOffMarket();
    }

    function step() external onlyLab {
        uint256 d = _debtValue();
        if (d == 0 || _equity() >= int256((d * LIQ_EQUITY_BPS) / 10_000)) return;
        ++liquidations;
        int256 e = _equity() - int256((d * 200) / 10_000);
        delete loans;
        lentL = 0;
        bal[0] = 0;
        bal[1] = e > 0 ? uint256(e) : 0;
    }

    function _owedAt(Loan memory l, uint160 p) private view returns (uint256 a0, uint256 a1) {
        (a0, a1) = LabMath.amountsAt(p, l.lo, l.hi, l.L);
        (uint256 g0, uint256 g1) = manager.getFeeGrowthInside(key.toId(), l.lo, l.hi);
        unchecked {
            g0 -= l.g0;
            g1 -= l.g1;
        }
        a0 += (FullMath.mulDiv(g0, l.L, 1 << 128) * premiumBps) / 10_000 + 1;
        a1 += (FullMath.mulDiv(g1, l.L, 1 << 128) * premiumBps) / 10_000 + 1;
    }

    function _healthy() private view {
        uint256 d = _debtValue();
        if (_equity() < int256((d * MIN_EQUITY_BPS) / 10_000)) revert Unhealthy();
    }

    // works whether or not the manager is already open (a strategy may borrow from inside a flash action)
    function _ensureKept(int24 lo, int24 hi) private {
        bytes32 h = keccak256(abi.encode(lo, hi));
        if (kept[h]) return;
        kept[h] = true;
        if (manager.isUnlocked()) _addDust(lo, hi);
        else manager.unlock(abi.encode(lo, hi));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        require(msg.sender == address(manager));
        (int24 lo, int24 hi) = abi.decode(raw, (int24, int24));
        _addDust(lo, hi);
        return "";
    }

    function _addDust(int24 lo, int24 hi) private {
        (BalanceDelta d,) = manager.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(lo, hi, int256(uint256(KEEP)), 0), "");
        _pay(key.currency0, d.amount0());
        _pay(key.currency1, d.amount1());
    }

    function _pay(Currency c, int128 d) private {
        if (d >= 0) return;
        manager.sync(c);
        LabTok(Currency.unwrap(c)).transfer(address(manager), uint128(-d));
        manager.settle();
    }
}
