// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {TransientStateLibrary} from "v4-core/libraries/TransientStateLibrary.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/types/BeforeSwapDelta.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {BitMath} from "v4-core/libraries/BitMath.sol";

import {CanaryBase} from "./CanaryBase.sol";
import {LogicBooks} from "./LogicBooks.sol";
import {LogicSleeves} from "./LogicSleeves.sol";
import {LogicOutside} from "./LogicOutside.sol";
import {LogicScore} from "./LogicScore.sol";
import {IRefOracle} from "./interfaces/IRefOracle.sol";
import {Score} from "./lib/Score.sol";
import {TransientSwapFrame} from "./lib/TransientSwapFrame.sol";
import "./lib/Types.sol";

// canary: a v4 hook where strategies earn capital by beating the reserve, which is where their money would otherwise be.
// this contract is only the front: hook callbacks (dynamic fee), the router and the views. books, sleeves,
// scoring and outside money live in four modules reached by delegatecall. see ICanary for the whole surface
//
//   anyone ──> CanaryHook ──delegatecall──> LogicBooks     deposit, exit, refill
//              (this file)   same storage   LogicSleeves   open, fund, run (the session), lp, swap
//                  │                        LogicScore     poke, stop, close
//                  │                        LogicOutside   lend idle money to vaults
//                  │
//   a swap ──> PoolManager ──> beforeSwap: pick the fee, open a frame (price, fee growth)
//                          ──> the pool prices the trade
//                          ──> afterSwap:  emit SwapMeasured, maybe ONE automatic run, maybe a margin sample
contract CanaryHook is CanaryBase, IUnlockCallback {
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    address public immutable BOOKS;
    address public immutable SLEEVES;
    address public immutable SCORE;
    address public immutable OUTSIDE;

    /// @notice Pool price and LP fee growth for the swap alone, before any automatic sleeve run.
    /// @dev Fee growth is for the input token, in Q128.128 per unit of liquidity, not a fee amount.
    event SwapMeasured(
        PoolId indexed poolId,
        bool zeroForOne,
        uint160 sqrtPriceBeforeX96,
        uint160 sqrtPriceAfterX96,
        int24 tickBefore,
        int24 tickAfter,
        uint128 liquidityBefore,
        uint256 feeGrowthDeltaX128
    );

    constructor(
        IPoolManager manager_,
        Currency currency0,
        Currency currency1,
        uint24 fee,
        int24 tickSpacing,
        IRefOracle oracle_,
        address admin_,
        Config memory cfg,
        address books_,
        address sleeves_,
        address score_,
        address outside_
    ) CanaryBase(manager_, currency0, currency1, fee, tickSpacing, oracle_, admin_, cfg) {
        require(cfg.alpha <= 7e17 && cfg.capFee <= 50_000 && cfg.baseFee <= cfg.capFee, "fee bounds");
        require(cfg.behindWindow != 0 && (cfg.behindPerYear <= 1e18 || cfg.behindPerYear == type(uint256).max), "behind");
        Hooks.validateHookPermissions(IHooks(address(this)), getHookPermissions());
        BOOKS = books_;
        SLEEVES = sleeves_;
        SCORE = score_;
        OUTSIDE = outside_;
        bookCount = 1; // book 0 exists from the start
        pidS = PoolKey(currency0, currency1, fee, tickSpacing, IHooks(address(this))).toId();
    }

    function key() external view returns (PoolKey memory) {
        return _key();
    }

    function pid() external view returns (PoolId) {
        return pidS;
    }

    // ================================================================ routing

    fallback(bytes calldata) external returns (bytes memory) {
        return _delegate(_route(msg.sig), msg.data);
    }

    // an explicit list. anything not on it (the modules' onUnlock included) cannot be reached from outside
    function _route(bytes4 sig) internal view returns (address) {
        if (
            sig == LogicSleeves.lp.selector || sig == LogicSleeves.swap.selector || sig == LogicSleeves.run.selector
                || sig == LogicSleeves.openSleeve.selector || sig == LogicSleeves.fund.selector
                || sig == LogicSleeves.release.selector || sig == LogicSleeves.setStrategy.selector
                || sig == LogicSleeves.postBond.selector || sig == LogicSleeves.withdrawBond.selector
                || sig == LogicSleeves.deleverage.selector || sig == LogicSleeves.setAuto.selector
                || sig == LogicSleeves.allowAuto.selector || sig == LogicSleeves.openBench.selector
                || sig == LogicSleeves.observe.selector || sig == LogicSleeves.marginS2.selector
        ) return SLEEVES;
        if (
            sig == LogicOutside.allowReceipt.selector || sig == LogicOutside.lend.selector
                || sig == LogicOutside.retireReceipt.selector || sig == LogicOutside.setScoring.selector
                || sig == LogicOutside.releaseVested.selector || sig == LogicOutside.trialRedeem.selector
                || sig == LogicOutside.refreshMarks.selector
                || sig == LogicOutside.redeemOutside.selector || sig == LogicOutside.redeemParked.selector
        ) return OUTSIDE;
        if (
            sig == LogicBooks.deposit.selector || sig == LogicBooks.exit.selector || sig == LogicBooks.bootstrap.selector
                || sig == LogicBooks.refill.selector || sig == LogicBooks.createBook.selector
        ) return BOOKS;
        if (
            sig == LogicScore.poke.selector || sig == LogicScore.stop.selector || sig == LogicScore.close.selector
                || sig == LogicScore.pokeDue.selector
                || sig == LogicScore.feesPending.selector
        ) return SCORE;
        revert BadRange();
    }

    function _delegate(address to, bytes memory data) internal returns (bytes memory) {
        (bool ok, bytes memory ret) = to.delegatecall(data);
        assembly ("memory-safe") {
            if iszero(ok) { revert(add(ret, 32), mload(ret)) }
            return(add(ret, 32), mload(ret))
        }
    }

    // every action that moves money goes through the manager's unlock, and comes back here:
    //
    //   module.fn() ──> manager.unlock(act, payload) ──> unlockCallback ──delegatecall──> the module that owns `act`
    //                                                         books: bootstrap, deposit, exit, refill
    //                                                         sleeves: session, fund, deleverage
    //                                                         score: poke, stop, close
    //
    // then _flush squares up with the manager before it returns, so every action ends owing nothing
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(manager)) revert NotManager();
        (uint8 act, bytes memory p) = abi.decode(data, (uint8, bytes));
        address to = act <= A_REFILL ? BOOKS : (act >= A_POKE || act == A_CLOSE ? SCORE : SLEEVES);
        (bool ok, bytes memory ret) = to.delegatecall(abi.encodeCall(LogicBooks.onUnlock, (act, p)));
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(ret, 32), mload(ret))
            }
        }
        _flush(); // every action ends square. modules that need the tokens earlier have flushed already
        return abi.decode(ret, (bytes));
    }

    // ================================================================ hook callbacks

    function getHookPermissions() public pure returns (Hooks.Permissions memory p) {
        p.beforeSwap = true; // the fee override
        p.afterSwap = true; // automatic runs. flags are part of the address, they cant be added to a live pool
        p.beforeDonate = true; // a donation bumps fee growth for whoever is in range
    }

    // a swap comes in here first. our own swaps (a sleeve moving) pass straight through. everyone else's:
    //
    //   read spot + tick ──> work out the fee ──> open a frame (spot, tick, fee growth, liquidity)
    //
    // the frame is closed in afterSwap, so SwapMeasured describes this swap and nothing around it
    function beforeSwap(address sender, PoolKey calldata poolKey, IPoolManager.SwapParams calldata params, bytes calldata)
        external
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (msg.sender != address(manager)) revert NotManager();
        // our own swaps are a sleeve repositioning, not flow
        if (sender == address(this)) return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
        PoolId id = _pid();
        (uint160 spot, int24 tick,,) = manager.getSlot0(id);
        bool zeroForOne = params.zeroForOne;
        uint24 fee = _dynFee(zeroForOne, spot);
        if (PoolId.unwrap(poolKey.toId()) == PoolId.unwrap(id)) {
            TransientSwapFrame.open(id, spot, tick, zeroForOne, _inputFeeGrowth(id, zeroForOne), manager.getLiquidity(id));
        }
        if (feeLive) {
            return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, fee | LPFeeLibrary.OVERRIDE_FEE_FLAG);
        }
        int256 a = params.amountSpecified;
        _recordShadow(a < 0 ? uint256(-a) : uint256(a), fee - BASE_FEE);
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    // the trade is already priced by now, nothing here can change what this swapper gets for it
    //
    //   afterSwap ──> close the frame, emit SwapMeasured
    //             ──> at most ONE automatic run (not mid payment, gas to spare, cooldown over, a big enough move)
    //             ──> try a margin sample                      neither of the last two can ever fail the swap
    function afterSwap(address sender, PoolKey calldata poolKey, IPoolManager.SwapParams calldata, BalanceDelta, bytes calldata)
        external
        returns (bytes4, int128)
    {
        if (msg.sender != address(manager)) revert NotManager();
        _emitSwapMeasurement(poolKey.toId());
        if (autoIds.length != 0 && !locked) _maybeAuto(sender);
        _observeQuiet();
        return (IHooks.afterSwap.selector, 0);
    }

    // Finish before any sleeve can trade or move liquidity. Pools other than the configured one have no frame.
    function _emitSwapMeasurement(PoolId id) private {
        (bool ok, uint160 price, int24 tick, bool zeroForOne, uint256 growth, uint128 liquidity) =
            TransientSwapFrame.take(id);
        if (!ok) return;
        (uint160 priceAfter, int24 tickAfter,,) = manager.getSlot0(id);
        uint256 delta;
        unchecked { delta = _inputFeeGrowth(id, zeroForOne) - growth; } // v4 fee growth wraps
        emit SwapMeasured(id, zeroForOne, price, priceAfter, tick, tickAfter, liquidity, delta);
    }

    function _inputFeeGrowth(PoolId id, bool zeroForOne) private view returns (uint256) {
        // StateLibrary's two adjacent global fee slots. v4 accrues swap fees only in the input token.
        uint256 slot = uint256(StateLibrary._getPoolStateSlot(id)) + StateLibrary.FEE_GROWTH_GLOBAL0_OFFSET;
        return uint256(manager.extsload(bytes32(zeroForOne ? slot : slot + 1)));
    }

    // the margin window fills from the pool's own life: every swap is a chance to take a sample, and a sample is one
    // slot write per bar. the check is a little cheaper than the call, so do it first. a failure here (locked during a
    // session, a bar that has not passed, anything at all) can never fail the swap.
    function _observeQuiet() private {
        if (GATE_S2 == 0 || locked || gasleft() < 60_000) return;
        bytes memory call_ = abi.encodeWithSelector(LogicSleeves.observe.selector);
        address to = SLEEVES;
        assembly ("memory-safe") {
            pop(delegatecall(sub(gas(), 30000), to, add(call_, 32), mload(call_), 0, 0))
        }
    }

    // at most ONE run per swap. it can fail, it cant fail the swap
    //
    //   not mid payment? ─> gas to spare? ─> whose turn (block.number % n)? ─> cooldown over? ─> moved enough, and allowed?
    //          │ no            │ no                                                │ no                  │ no
    //          └───────────────┴───────────── skip, the swap goes on ──────────────┴─────────────────────┘
    //   all yes ──> start the cooldown ──> delegatecall autoRun with a gas cap ──> a run that WORKED moves the start tick
    function _maybeAuto(address swapper) private {
        // a router that has sync()ed and not settled yet is in the middle of paying. our own settling would break it
        if (!manager.getSyncedCurrency().isAddressZero()) return;
        // not enough gas to give the run its share and still finish the swap: skip, without using up the cooldown.
        // so a stingy gas limit cant burn a sleeve's turn
        if (gasleft() < (AUTO_GAS * 64) / 63 + AUTO_SPARE) return;
        // whose turn this block is. one candidate, no searching: with five rules on, each gets every fifth block
        uint32 id = autoIds[block.number % autoIds.length];
        AutoRule memory a = autoRule[id];
        if (block.timestamp < uint256(a.lastAt) + a.cooldown) return;
        (, int24 tick,,) = manager.getSlot0(_pid());
        int24 moved = tick > a.lastTick ? tick - a.lastTick : a.lastTick - tick;
        if (moved < a.trigger || !autoAllowed[sleeves[id].strategy]) return;
        // the cooldown starts whether the run works or not, otherwise a broken strategy gets retried by every swap
        autoRule[id].lastAt = uint40(block.timestamp);
        bytes memory call_ = abi.encodeCall(LogicSleeves.autoRun, (id, swapper));
        address to = SLEEVES;
        bool ok;
        // no return data is copied, so a huge revert message cant eat the swap's gas either
        assembly ("memory-safe") {
            ok := delegatecall(AUTO_GAS, to, add(call_, 32), mload(call_), 0, 0)
        }
        // only a run that WORKED moves the starting tick. the swap that makes the move is often ahead of the feed, so
        // the strategy finds nothing to do yet: it gets another go after the cooldown without needing a new move
        if (ok) autoRule[id].lastTick = tick;
        emit AutoRan(id, ok);
    }

    function autoCount() external view returns (uint8) {
        return uint8(autoIds.length);
    }

    // the approved receipts, empty slots left out
    function receiptList() external view returns (address[] memory list) {
        list = new address[](MAX_RECEIPTS);
        uint256 n;
        for (uint256 bits = slotsUsed; bits != 0; bits &= bits - 1) {
            list[n++] = receipts[BitMath.leastSignificantBit(bits)];
        }
        assembly ("memory-safe") {
            mstore(list, n)
        }
    }

    function beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external view returns (bytes4) {
        if (msg.sender != address(manager)) revert NotManager();
        revert NoDonations();
    }

    // a swap that corrects the pool toward the feed pays clamp(alpha * gap, base, cap). everyone else, and everyone
    // when the feed is stale or broken, pays base
    //
    //   fee
    //   cap  ┤                    ╭─────────
    //        │                 ╱
    //   base ┼───────────────╱                 the gap between pool and feed, for a swap that CLOSES it.
    //        └───────────────┴──────────────   a swap that widens it pays base
    function _dynFee(bool zeroForOne, uint160 spot) internal view returns (uint24) {
        (uint160 feed,, uint256 age, bool bad) = _read();
        if (bad || age > MAX_AGE) return BASE_FEE;
        bool above = spot > feed;
        if (above != zeroForOne) return BASE_FEE;
        uint256 ratio = Score.priceRatio(spot, feed);
        uint256 gap = above ? ratio - WAD : WAD - ratio;
        uint256 f = FullMath.mulDiv(FullMath.mulDiv(gap, ALPHA, WAD), 1e6, WAD);
        if (f <= BASE_FEE) return BASE_FEE;
        return f >= CAP_FEE ? CAP_FEE : uint24(f);
    }

    // one sstore for both counters, saturating
    function _recordShadow(uint256 vol, uint256 feeExtra) internal {
        if (vol > type(uint128).max) vol = type(uint128).max;
        uint256 extra = vol * feeExtra;
        assembly ("memory-safe") {
            let slot := _shadowVol.slot
            let w := sload(slot)
            let mask := 0xffffffffffffffffffffffffffffffff
            let v := add(and(w, mask), vol)
            if gt(v, mask) { v := mask }
            let e := add(shr(128, w), extra)
            if gt(e, mask) { e := mask }
            sstore(slot, or(shl(128, e), v))
        }
    }

    function currentFee(bool zeroForOne) external view returns (uint24) {
        (uint160 spot,,,) = manager.getSlot0(_pid());
        return _dynFee(zeroForOne, spot);
    }

    function shadowVol() external view returns (uint256) {
        return _shadowVol;
    }

    function shadowExtra() external view returns (uint256) {
        return _shadowExtra;
    }

    // live to shadow is instant, shadow to live waits a day
    function requestLive() external {
        if (msg.sender != admin) revert NotAdmin();
        liveAt = block.timestamp + 1 days;
    }

    function activateLive() external {
        if (msg.sender != admin) revert NotAdmin();
        if (liveAt == 0 || block.timestamp < liveAt) revert NotDue();
        feeLive = true;
        liveAt = 0;
        emit FeeMode(true);
    }

    function setShadow() external {
        if (msg.sender != admin) revert NotAdmin();
        feeLive = false;
        liveAt = 0;
        emit FeeMode(false);
    }

    function syncBaseFee() external {
        manager.updateDynamicLPFee(_key(), BASE_FEE);
    }

    // ================================================================ views

    // values are half finished while a strategy is running, so nobody gets to read them then
    modifier settled() {
        if (operator != address(0)) revert InSession();
        _;
    }

    function inventory() external view returns (int256 a0, int256 a1) {
        if (operator == address(0)) revert NoSession();
        Sleeve storage s = sleeves[openId];
        return (int256(s.idle0) + sNet0, int256(s.idle1) + sNet1);
    }

    // for the strategy that is running: what its positions are worth right now and the most they may be worth when
    // the session ends. the limit depends on the SHAPE of the positions, so place first, then ask, then trim evenly
    function positionLimit() external view returns (uint256 inPositions, uint256 cap) {
        if (operator == address(0)) revert NoSession();
        Sleeve storage s = sleeves[openId];
        uint256 pt0;
        (inPositions, pt0) = _principal(s, sRef);
        // the sleeve's idle is only written back at the end, so correct the book for what our calls have moved
        int256 nav = int256(_bookNav(s.book, sRef, openId, inPositions)) + _signedVal(sNet0, sRef, true)
            + _signedVal(sNet1, sRef, false);
        cap = _positionCap(s, nav > 0 ? uint256(nav) : 0, sRef, inPositions, pt0);
    }

    function _signedVal(int256 a, uint160 p, bool isToken0) private pure returns (int256) {
        uint256 m = a < 0 ? uint256(-a) : uint256(a);
        int256 v = int256(isToken0 ? _val(m, 0, p) : m);
        return a < 0 ? -v : v;
    }

    function getSleeve(uint32 id) external view returns (Sleeve memory) {
        return sleeves[id];
    }

    function getOutside(uint32 id) external view returns (Outside memory) {
        return outside[id];
    }

    function getBook(uint8 book) external view returns (Book memory) {
        return books[book];
    }

    function getBench() external view returns (Bench memory) {
        return bench;
    }

    function liveSleeves() external view returns (uint32[] memory) {
        return live;
    }

    // at the feed's price. 0 while the feed is unusable
    function sleeveValue(uint32 id) external view settled returns (uint256 v) {
        (uint160 p,,, bool bad) = _read();
        if (!bad) (v,) = _sleeveValue(sleeves[id], p);
    }

    function bookNav(uint8 book) external view settled returns (uint256) {
        (uint160 p,,, bool bad) = _read();
        return bad ? 0 : _bookNav(book, p);
    }

    // the crash limit on a resting sleeve, at the feed's price right now: what its positions are worth, and the most
    // they may be worth. positionLimit() is the same question asked from inside a session; this is the one a depositor
    // can ask between checks. `ok` is false while the feed is unusable, so a caller never reads a bad price as "no cap"
    function positionCap(uint32 id)
        external
        view
        settled
        returns (uint256 inPositions, uint256 cap, bool ok)
    {
        (uint160 p,,, bool bad) = _read();
        if (bad) return (0, 0, false);
        Sleeve storage s = sleeves[id];
        uint256 pt0;
        (inPositions, pt0) = _principal(s, p);
        cap = _positionCap(s, _bookNav(s.book, p), p, inPositions, pt0);
        ok = true;
    }

    function pendingTranches(uint32 id) external view returns (uint256) {
        return tr[id].length - trHead[id];
    }

    function currentMode() external view returns (Mode m) {
        (,, m,) = _evaluate();
    }
}
