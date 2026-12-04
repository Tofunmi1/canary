// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/types/BeforeSwapDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {CanaryMath} from "./CanaryMath.sol";
import {ICanaryMeter, Pos} from "./interfaces/ICanaryMeter.sol";
import {TransientSlots} from "./lib/TransientSlots.sol";

interface IERC20Min {
    function balanceOf(address) external view returns (uint256);
    function transfer(address, uint256) external returns (bool);
    function transferFrom(address, address, uint256) external returns (bool);
}

/// @notice Reference price source (sqrt price X96, token1 per token0) with an update timestamp.
interface IRefOracle {
    function latest() external view returns (uint160 sqrtPriceX96, uint256 updatedAt);
}

struct CanaryParams {
    uint256 epochLen;      // seconds per epoch
    uint256 b;             // score scale (WAD fraction of NAV): an epoch excess of +-b is a full win / loss
    uint256 lambda;        // bet fraction (WAD, <= 1)
    uint256 w0;            // starting capital weight of a candidate (WAD)
    uint256 mCap;          // wealth cap / promotion multiple M (WAD): max candidate weight = w0 * M
    uint32 promoEpochs;    // consecutive epochs at the cap required before promotion
    uint256 notice;        // promotion notice (seconds): depositors may exit before it executes
    uint256 maxDev;        // max |sqrt spot - sqrt ref| / sqrt ref (WAD) for deposits and intents
    uint256 leakInc;       // per-epoch value-leak allowance of the incumbent (WAD of NAV)
    uint256 leakCand;      // per-epoch value-leak allowance of a candidate (WAD of NAV)
    uint256 lossLimit;     // epoch raw return below -lossLimit freezes a candidate and slashes its bond
    uint256 stopLoss;      // a candidate whose running epoch excess is below -stopLoss (WAD of the sleeve) can be stopped by anyone
    uint256 phi;           // performance fee rate on excess gains (WAD)
    uint256 minBond;       // minimum candidate bond (token1)
    uint256 maxOracleAge;  // seconds
    uint256 rawFloor;      // dual gate: an epoch counts toward promotion only if the sleeve's raw return beat the full-range twin's by at least -rawFloor (WAD)
    uint256 stressGap;     // price gap (WAD, e.g. 2e17 = 20%) a candidate is stress-tested against
    uint256 stressBudget;  // max loss of pool NAV (WAD) a candidate may cause in that gap: its weight is capped at budget / stress loss
}

/// @title Canary (small version): every strategy starts small and earns its capital.
/// @notice A v4 hook that is also the pool's only liquidity manager. Strategies run in isolated "sleeves" (salted
/// hook-owned positions); curators sign EIP-712 intents; the hook checks vault value at the reference price at the end
/// of every action, scores sleeves each epoch against the incumbent and two passive twins, sizes each candidate's capital
/// with a betting-wealth rule (CanaryMath), pays a high-water-mark fee on excess only, promotes by re-keying authority,
/// and lets depositors exit in kind without any oracle.
/// @dev Small version: single pool, ERC20 pairs only (no native ETH), endpoint (not per-swap) delta-adjusted scoring,
/// no dead-man switch, no yield module. Not audited. Deploy at an address with the hook flags (see getHookPermissions).
contract CanaryHook is IUnlockCallback {   // does not inherit IHooks: it enables only beforeAddLiquidity, beforeSwap, afterSwap and beforeDonate, so the stubs for the rest would be dead code
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    // ------------------------------------------------------------------ constants / immutables
    uint256 internal constant WAD = 1e18;
    uint128 internal constant TW_L = 1e24;        // liquidity of the virtual twins (returns are normalised)
    uint8 internal constant MAX_SLEEVES = 4;
    uint8 internal constant NONE = 0; uint8 internal constant ACTIVE = 1; uint8 internal constant FROZEN = 2;
    uint8 internal constant A_INTENT = 1; uint8 internal constant A_EXIT = 2; uint8 internal constant A_REDUCE = 3;
    bytes32 internal constant DOMAIN_TYPEHASH = keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 internal constant INTENT_TYPEHASH = keccak256("Intent(uint8 sleeve,uint256 nonce,uint256 deadline,uint256 maxLeakWad,bytes32 opsHash)");

    IPoolManager public immutable manager;
    IRefOracle public immutable oracle;
    ICanaryMeter public immutable meter;          // pool-native fee meter + passage clock (range twins read it)
    address public immutable owner;
    uint256 internal immutable EPOCH_LEN; uint256 internal immutable B; uint256 internal immutable LAMBDA; uint256 internal immutable W0;
    uint256 internal immutable M_CAP; uint32 internal immutable PROMO_EPOCHS; uint256 internal immutable NOTICE; uint256 internal immutable MAX_DEV;
    uint256 internal immutable LEAK_INC; uint256 internal immutable LEAK_CAND; uint256 internal immutable LOSS_LIMIT; uint256 internal immutable PHI; uint256 internal immutable STOP;
    uint256 internal immutable MIN_BOND; uint256 internal immutable MAX_AGE;
    uint256 internal immutable RAW_FLOOR; uint256 internal immutable SQ_UP; uint256 internal immutable SQ_DN; uint256 internal immutable GAP; uint256 internal immutable STRESS_BUDGET;   // sqrt(1+gap), sqrt(1-gap) in WAD

    // ------------------------------------------------------------------ storage
    struct Sleeve {
        address curator; uint8 status; uint32 epochsAtCap; uint256 bond; uint256 W; uint256 nonce; uint256 promoAt;
        int24 twLo; int24 twHi; uint256 twIn0; uint256 twIn1;      // range twin: ticks and meter growth (X96) at start
        uint256 navS; uint256 dS; uint256 rtS; uint256 rtdS;       // segment-start snapshots (sleeve, range twin)
        int256 accH; int256 accR; int256 accRT;                    // epoch accumulators: hedged, raw, range twin hedged
        uint256 navEpoch; uint256 leak; int256 cumG; int256 peakG; // epoch-start NAV, leak used, gain ledger (token1)
        int256 accT0; int256 incH0; int256 accTR0;                                // twin / incumbent accumulators when this sleeve's sub-epoch began
    }
    PoolKey internal key; PoolId public pid; bool public ready;
    uint8 public count; uint8 public incumbent;
    Sleeve[4] internal sleeves; mapping(uint8 => Pos[]) internal pos;
    uint160 internal sqrtRS; uint256 internal twNavS; uint256 internal twdS; int256 internal accT; int256 internal accTR; uint256 internal twG0; uint256 internal twG1;
    uint160 internal sqrtMin; uint160 internal sqrtMax;
    uint256 internal epochStart; uint256 public epochIdx;
    mapping(address => uint256) public shares; uint256 public totalShares; uint256 public totalBond;
    uint128 public lastSwapBlock; uint128 internal lastOracleT; bool private _l;   // one slot: both written on every swap

    // ------------------------------------------------------------------ events
    event Receipt(uint8 indexed sleeve, address indexed curator, uint256 leakWad, uint256 navBefore, uint256 navAfter, uint256 epoch);
    event EpochSettled(uint256 indexed epoch, uint8 indexed sleeve, int256 excessWad, int256 scoreWad, uint256 wealthWad, int256 gainToken1, uint256 feeShares);
    event Frozen(uint8 indexed sleeve, uint256 slashedBond);
    event PromotionAnnounced(uint8 indexed sleeve, uint256 executableAt);
    event Promoted(uint8 indexed newIncumbent, uint8 indexed oldIncumbent);
    event Deposit(address indexed to, uint256 shares, uint256 value);
    event ExitInKind(address indexed to, uint256 shares);
    event CandidateRegistered(uint8 indexed sleeve, address indexed curator, uint256 bond, int24 twinLo, int24 twinHi);

    // ------------------------------------------------------------------ errors (custom errors: smaller code than strings)
    error BadIntent();
    error BadSigner();
    error BondTouched();
    error Book();
    error BookNew();
    error EpochRunning();
    error LeakOverEpoch();
    error LeakOverSigned();
    error Locked();
    error ManagerOnly();
    error NoDonations(); error StopNotHit(); error NotCandidate();
    error NotEligible();
    error NotReady();
    error OpsHash();
    error OverCapacity();
    error PullFailed();
    error Register();
    error SameBlockSwap();
    error Setup();
    error Shares();
    error SpotFarFromReference();
    error StaleReference();
    error TwinOffGrid();
    error VaultOnly();
    error WithinCap();
    error ZeroShares();

    modifier lock() { require(!_l, Locked()); _l = true; _; _l = false; }

    constructor(IPoolManager _manager, IRefOracle _oracle, address _owner, CanaryParams memory p, ICanaryMeter _meter) {
        manager = _manager; oracle = _oracle; owner = _owner; meter = _meter;
        EPOCH_LEN = p.epochLen; B = p.b; LAMBDA = p.lambda; W0 = p.w0; M_CAP = p.mCap; PROMO_EPOCHS = p.promoEpochs; NOTICE = p.notice;
        MAX_DEV = p.maxDev; LEAK_INC = p.leakInc; LEAK_CAND = p.leakCand; LOSS_LIMIT = p.lossLimit; STOP = p.stopLoss; PHI = p.phi; MIN_BOND = p.minBond; MAX_AGE = p.maxOracleAge;
        RAW_FLOOR = p.rawFloor; GAP = p.stressGap; STRESS_BUDGET = p.stressBudget;
        SQ_UP = _isqrt((WAD + p.stressGap) * WAD); SQ_DN = _isqrt((WAD - p.stressGap) * WAD);
    }
    function _isqrt(uint256 x) private pure returns (uint256 r) {
        if (x == 0) return 0;
        r = x; uint256 y = (x >> 1) + 1;
        while (y < r) { r = y; y = (x / y + y) >> 1; }
    }

    function getHookPermissions() public pure returns (Hooks.Permissions memory perms) {
        perms.beforeAddLiquidity = true;  // curated pool: only this vault may add liquidity
        perms.beforeDonate = true;        // donations would inflate feeGrowth (the twins' fee base): blocked
        perms.beforeSwap = true;          // meter: cache the state the swap starts from
        perms.afterSwap = true;           // records the last swap block (same-block deposit guard) and meters the swap
    }

    // ================================================================== hook callbacks
    function beforeAddLiquidity(address sender, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata) external view returns (bytes4) {
        require(msg.sender == address(manager), ManagerOnly());
        require(sender == address(this), VaultOnly());
        return IHooks.beforeAddLiquidity.selector;
    }
    function beforeSwap(address, PoolKey calldata k, SwapParams calldata params, bytes calldata) external returns (bytes4, BeforeSwapDelta, uint24) {
        require(msg.sender == address(manager), ManagerOnly());
        // cache the start state in this contract's transient storage; afterSwap hands it to the meter in one call
        PoolId id = k.toId();
        (uint160 sp, int24 tick,,) = manager.getSlot0(id);
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(id);
        TransientSlots.cacheSwapStart(sp, tick, params.zeroForOne, params.zeroForOne ? g0 : g1, manager.getLiquidity(id));
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }
    function afterSwap(address, PoolKey calldata k, SwapParams calldata, BalanceDelta, bytes calldata) external returns (bytes4, int128) {
        require(msg.sender == address(manager), ManagerOnly());
        // forge-lint: disable-next-line(unsafe-typecast)
        lastSwapBlock = uint128(block.number);
        (bool ok, uint160 sA, int24 tA, bool zf, uint256 growA, uint128 liqA) = TransientSlots.takeSwapStart();
        if (ok) meter.record(k, sA, tA, zf, growA, liqA);
        // The scoring checkpoint is the first swap after each oracle round (Chainlink: 0.5% deviation or heartbeat). Nobody has to
        // call anything and the curator cannot choose the moment. Skipped while this contract is acting (an intent runs its own
        // checkpoints) and it never blocks a swap on a missing or stale reference.
        if (ready && !_l) {
            try oracle.latest() returns (uint160 sR, uint256 t) {
                if (sR > 0 && t != lastOracleT && t <= block.timestamp && block.timestamp - t <= MAX_AGE) {
                    // forge-lint: disable-next-line(unsafe-typecast)
                    lastOracleT = uint128(t); _checkpoint(sR);
                }
            } catch {}
        }
        return (IHooks.afterSwap.selector, 0);
    }
    function beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) { revert NoDonations(); }

    // ================================================================== setup
    /// @notice One-time setup: binds the pool, creates the incumbent sleeve (id 0) with its range twin, starts the full-range twin.
    function initialize(PoolKey calldata k, address incumbentCurator, int24 twLo, int24 twHi) external lock {
        require(msg.sender == owner && !ready, Setup());
        key = k; pid = k.toId(); ready = true;
        meter.init(k);
        sqrtMin = TickMath.getSqrtPriceAtTick(TickMath.minUsableTick(k.tickSpacing));
        sqrtMax = TickMath.getSqrtPriceAtTick(TickMath.maxUsableTick(k.tickSpacing));
        uint160 sqrtR = _ref();
        (twG0, twG1) = manager.getFeeGrowthGlobals(pid);
        (twNavS, twdS) = _twinVal(sqrtR); sqrtRS = sqrtR;
        _newSleeve(0, incumbentCurator, 0, twLo, twHi, sqrtR);
        incumbent = 0; count = 1; epochStart = block.timestamp;
    }

    /// @notice Anyone may propose a candidate strategy by posting a bond (token1). It starts at weight w0 and must earn the rest.
    /// `twLo/twHi` is the candidate's declared starting range; a passive twin at that range is the benchmark for its re-ranging skill.
    function registerCandidate(address curator, int24 twLo, int24 twHi, uint256 bond) external lock returns (uint8 id) {
        require(ready && count < MAX_SLEEVES && bond >= MIN_BOND, Register());
        id = count; count++;
        _pull(key.currency1, msg.sender, bond); totalBond += bond;
        uint160 sqrtR = _ref(); _checkpoint(sqrtR);
        _newSleeve(id, curator, bond, twLo, twHi, sqrtR);
        emit CandidateRegistered(id, curator, bond, twLo, twHi);
    }

    function _newSleeve(uint8 id, address curator, uint256 bond, int24 twLo, int24 twHi, uint160 sqrtR) internal {
        // the range twin's fee base comes from the meter, so its range must be whole meter buckets (no probe position needed)
        require(meter.aligned(pid, twLo, twHi), TwinOffGrid());
        Sleeve storage s = sleeves[id];
        s.curator = curator; s.status = ACTIVE; s.bond = bond; s.W = WAD; s.twLo = twLo; s.twHi = twHi;
        (s.twIn0, s.twIn1) = meter.growthInTicks(pid, twLo, twHi);
        (s.rtS, s.rtdS) = _rtVal(id, sqrtR);
        s.navS = 0; s.dS = 0; s.navEpoch = 0;
    }

    // ================================================================== deposits and in-kind exit
    function deposit(uint256 a0, uint256 a1, address to) external lock returns (uint256 minted) {
        require(ready && lastSwapBlock != block.number, SameBlockSwap());
        uint160 sqrtR = _ref(); _guard(sqrtR);
        uint256 navBefore = _nav(sqrtR);
        uint256 value = CanaryMath.toToken1(a0, sqrtR) + a1;
        minted = totalShares == 0 ? value : FullMath.mulDiv(value, totalShares, navBefore);
        require(minted > 0, ZeroShares());
        _pull(key.currency0, msg.sender, a0); _pull(key.currency1, msg.sender, a1);
        shares[to] += minted; totalShares += minted;
        emit Deposit(to, minted, value);
    }

    /// @notice Exit in kind: pro-rata idle tokens plus pro-rata liquidity of every sleeve position. Needs no oracle and
    /// works while sleeves are frozen or curators are gone. Accrued fees of withdrawn positions stay in the vault.
    function exit(uint256 sharesIn, address to) external lock {
        require(shares[msg.sender] >= sharesIn && sharesIn > 0, Shares());
        uint256 total = totalShares;
        // idle (excluding bonds)
        uint256 i0 = FullMath.mulDiv(IERC20Min(Currency.unwrap(key.currency0)).balanceOf(address(this)), sharesIn, total);
        uint256 i1 = FullMath.mulDiv(IERC20Min(Currency.unwrap(key.currency1)).balanceOf(address(this)) - totalBond, sharesIn, total);
        // sleeve snapshots scale with the pro-rata outflow so segment returns stay flow-free
        for (uint8 id; id < count; id++) { sleeves[id].navS = FullMath.mulDiv(sleeves[id].navS, total - sharesIn, total); }
        shares[msg.sender] -= sharesIn; totalShares -= sharesIn;
        manager.unlock(abi.encode(A_EXIT, abi.encode(to, sharesIn, total)));
        if (i0 > 0) IERC20Min(Currency.unwrap(key.currency0)).transfer(to, i0);
        if (i1 > 0) IERC20Min(Currency.unwrap(key.currency1)).transfer(to, i1);
        emit ExitInKind(to, sharesIn);
    }

    // ================================================================== signed intents
    struct Intent { uint8 sleeve; uint256 nonce; uint256 deadline; uint256 maxLeakWad; bytes32 opsHash; }
    struct Mod { int24 lo; int24 hi; int128 dL; }
    struct SwapOp { bool on; bool zeroForOne; uint128 amountIn; }

    function intentDigest(Intent calldata it) public view returns (bytes32) {
        bytes32 dom = keccak256(abi.encode(DOMAIN_TYPEHASH, keccak256("Canary"), keccak256("1"), block.chainid, address(this)));
        return keccak256(abi.encodePacked("\x19\x01", dom, keccak256(abi.encode(INTENT_TYPEHASH, it.sleeve, it.nonce, it.deadline, it.maxLeakWad, it.opsHash))));
    }

    /// @notice Anyone may execute a curator-signed intent. The hook values the whole vault at the reference price before and
    /// after; the action reverts if value leaks beyond the signed limit or the epoch allowance, or if the sleeve exceeds its cap.
    function executeIntent(Intent calldata it, Mod[] calldata mods, SwapOp calldata sw, bytes calldata sig) external lock {
        Sleeve storage s = sleeves[it.sleeve];
        require(s.status == ACTIVE && block.timestamp <= it.deadline && it.nonce == s.nonce, BadIntent());
        s.nonce++;
        require(keccak256(abi.encode(mods, sw)) == it.opsHash, OpsHash());
        require(meter.recover(intentDigest(it), sig) == s.curator, BadSigner());
        uint160 sqrtR = _ref(); _guard(sqrtR);
        _checkpoint(sqrtR);
        uint256 navBefore = _nav(sqrtR); (uint256 vBefore,) = _sleeveVal(it.sleeve, sqrtR);
        manager.unlock(abi.encode(A_INTENT, abi.encode(it.sleeve, mods, sw)));
        require(IERC20Min(Currency.unwrap(key.currency1)).balanceOf(address(this)) >= totalBond, BondTouched());
        uint256 navAfter = _nav(sqrtR);
        uint256 leak = navBefore > navAfter ? FullMath.mulDiv(navBefore - navAfter, WAD, navBefore) : 0;
        if (leak < 1e9) leak = 0; // rounding dust
        require(leak <= it.maxLeakWad, LeakOverSigned());
        s.leak += leak;
        require(s.leak <= (it.sleeve == incumbent ? LEAK_INC : LEAK_CAND), LeakOverEpoch());
        (uint256 vAfter,) = _sleeveVal(it.sleeve, sqrtR);
        require(vAfter <= FullMath.mulDiv(_weight(it.sleeve), navAfter, WAD) || vAfter <= vBefore, OverCapacity());
        _resnap(sqrtR);
        emit Receipt(it.sleeve, s.curator, leak, navBefore, navAfter, epochIdx);
    }

    /// @notice Anyone may shrink a sleeve that holds more than its capital cap (e.g. after a loss or freeze) back to the cap.
    function forceDeleverage(uint8 id) external lock {
        uint160 sqrtR = _ref(); _checkpoint(sqrtR);
        (uint256 v,) = _sleeveVal(id, sqrtR); uint256 nav = _nav(sqrtR);
        uint256 cap = FullMath.mulDiv(_weight(id), nav, WAD);
        require(v > cap && v > 0, WithinCap());
        _reduce(id, WAD - FullMath.mulDiv(cap, WAD, v), sqrtR);
    }
    function _reduce(uint8 id, uint256 fracWad, uint160 sqrtR) internal {
        manager.unlock(abi.encode(A_REDUCE, abi.encode(id, fracWad)));
        _resnap(sqrtR);
    }

    // ================================================================== epochs: scoring, capacity, fees
    function settleEpoch() external lock {
        require(ready && block.timestamp >= epochStart + EPOCH_LEN, EpochRunning());
        uint160 sqrtR = _ref(); _checkpoint(sqrtR);
        uint256 navTot = _nav(sqrtR); int256 incH = sleeves[incumbent].accH;   // read before the loop resets it
        for (uint8 id; id < count; id++) if (sleeves[id].status == ACTIVE) _close(id, navTot, incH, true);
        accT = 0; accTR = 0; epochStart = block.timestamp; epochIdx++;
    }

    /// @notice Anyone may stop a candidate whose running excess over its benchmarks has fallen below -stopLoss: all its positions are
    /// withdrawn (no swap, so no price risk added; it works even when the pool is off the reference) and its sub-epoch is scored
    /// now, which cuts its wealth in proportion to the loss. This is the bound the betting rule needs: no epoch loses much more than
    /// the stop level, except for a price gap between two checkpoints (see research/CANARY_JUDGE_REPLAY.md, section 7).
    function stopSleeve(uint8 id) external lock {
        Sleeve storage s = sleeves[id];
        require(id != incumbent && s.status == ACTIVE, NotCandidate());
        uint160 sqrtR = _ref(); _checkpoint(sqrtR);
        int256 incH = sleeves[incumbent].accH;
        require(_excess(s, id, incH) <= -int256(STOP), StopNotHit());
        _reduce(id, WAD, sqrtR);
        _close(id, _nav(sqrtR), incH, false);
    }

    /// @dev excess of a sleeve's hedged return this sub-epoch over the best of: the full-range twin, its own range twin and
    /// (for candidates) the incumbent, each since the sleeve's sub-epoch began.
    function _excess(Sleeve storage s, uint8 id, int256 incH) internal view returns (int256) {
        int256 bench = accT - s.accT0; if (s.accRT > bench) bench = s.accRT;
        if (id != incumbent && sleeves[incumbent].status == ACTIVE && incH - s.incH0 > bench) bench = incH - s.incH0;
        return s.accH - bench;
    }

    /// @dev scores one sleeve's (sub-)epoch: fee on excess gains above its high-water mark, betting-wealth step, freeze on a raw loss.
    function _close(uint8 id, uint256 navTot, int256 incH, bool full) internal {
        Sleeve storage s = sleeves[id];
        int256 e = _excess(s, id, incH);
        int256 g = int256(s.navEpoch) * e / int256(WAD);   // dollar excess over benchmarks (not clipped)
        s.cumG += g; uint256 feeShares;
        if (s.cumG > s.peakG && navTot > 0) {
            uint256 feeVal = FullMath.mulDiv(uint256(s.cumG - s.peakG), PHI, WAD); s.peakG = s.cumG;
            feeShares = FullMath.mulDiv(feeVal, totalShares, navTot);
            if (feeShares > 0) { shares[s.curator] += feeShares; totalShares += feeShares; }
        }
        if (id != incumbent) {
            s.W = CanaryMath.betStep(s.W, e, B, LAMBDA, M_CAP);
            s.epochsAtCap = s.W >= M_CAP && s.accR - (accTR - s.accTR0) >= -int256(RAW_FLOOR) ? s.epochsAtCap + 1 : 0;   // dual gate: hedged win AND raw not far behind the twin
            if (s.accR < -int256(LOSS_LIMIT)) { totalBond -= s.bond; emit Frozen(id, s.bond); s.bond = 0; s.status = FROZEN; s.epochsAtCap = 0; }
        }
        emit EpochSettled(epochIdx, id, e, e * int256(WAD) / int256(B), s.W, g, feeShares);
        s.accH = 0; s.accR = 0; s.accRT = 0; s.leak = 0; s.navEpoch = s.navS;
        if (full) { s.accT0 = 0; s.incH0 = 0; s.accTR0 = 0; } else { s.accT0 = accT; s.incH0 = incH; s.accTR0 = accTR; }
    }

    // ================================================================== promotion (migration by re-keying authority)
    function announcePromotion(uint8 id) external {
        Sleeve storage s = sleeves[id];
        require(id != incumbent && s.status == ACTIVE && s.epochsAtCap >= PROMO_EPOCHS, NotEligible());
        s.promoAt = block.timestamp + NOTICE; emit PromotionAnnounced(id, s.promoAt);
    }
    function promote(uint8 id) external lock {
        Sleeve storage s = sleeves[id];
        require(s.promoAt != 0 && block.timestamp >= s.promoAt && s.status == ACTIVE && s.epochsAtCap >= PROMO_EPOCHS, NotReady());
        uint8 old = incumbent; incumbent = id; s.promoAt = 0; s.epochsAtCap = 0; s.W = WAD;
        sleeves[old].W = WAD; sleeves[old].epochsAtCap = 0;   // the old incumbent re-enters as a candidate at weight w0
        emit Promoted(id, old);                                // no liquidity moves: only signing authority and the cap change
    }

    /// @notice Anyone can force a checkpoint (bounds how long price moves go unobserved).
    function poke() external lock { _checkpoint(_ref()); }

    // ================================================================== views
    function weightWad(uint8 id) external view returns (uint256) { return _weight(id); }
    function sleeveInfo(uint8 id) external view returns (address curator, uint8 status, uint256 bond, uint256 wealth, uint32 epochsAtCap, int256 cumGain, uint256 leakUsed) {
        Sleeve storage s = sleeves[id]; return (s.curator, s.status, s.bond, s.W, s.epochsAtCap, s.cumG, s.leak);
    }
    function navAtRef() external view returns (uint256) { return _nav(_ref()); }
    function sleeveValueAtRef(uint8 id) external view returns (uint256 v) { (v,) = _sleeveVal(id, _ref()); }
    function positionCount(uint8 id) external view returns (uint256) { return pos[id].length; }
    function lastCheckpointRef() external view returns (uint160) { return sqrtRS; }   // reference price of the latest scoring checkpoint

    // ================================================================== internals: valuation and scoring
    function _ref() internal view returns (uint160 sqrtR) {
        (uint160 s, uint256 t) = oracle.latest();
        require(s > 0 && block.timestamp - t <= MAX_AGE, StaleReference());
        sqrtR = s;
    }
    function _guard(uint160 sqrtR) internal view {
        (uint160 spot,,,) = manager.getSlot0(pid);
        uint256 d = spot > sqrtR ? spot - sqrtR : sqrtR - spot;
        require(FullMath.mulDiv(d, WAD, sqrtR) <= MAX_DEV, SpotFarFromReference());
    }
    function _weight(uint8 id) internal view returns (uint256) {
        if (sleeves[id].status != ACTIVE) return 0;
        if (id != incumbent) return _candW(id);
        uint256 used;
        for (uint8 j; j < count; j++) if (j != incumbent && sleeves[j].status == ACTIVE) used += _candW(j);
        return used >= WAD ? 0 : WAD - used;
    }
    /// @dev a candidate's weight: w0 * wealth, capped so that a price gap of GAP costs the pool at most STRESS_BUDGET of NAV.
    /// The stress loss is the sleeve's own hedged loss over the gap from the last checkpoint (principal only, positions at their
    /// current ticks); it is an upper bound on its loss relative to the full-range twin.
    function _candW(uint8 id) internal view returns (uint256 w) {
        w = FullMath.mulDiv(W0, sleeves[id].W, WAD);
        if (STRESS_BUDGET == 0) return w;
        uint256 l = meter.gapLoss(pos[id], sqrtRS, SQ_UP, SQ_DN, GAP);
        if (l > 0) { uint256 c = FullMath.mulDiv(STRESS_BUDGET, WAD, l); if (c < w) w = c; }
    }
    function _sleeveVal(uint8 id, uint160 sqrtR) internal view returns (uint256 val, uint256 ethVal) {
        Pos[] storage ps = pos[id];
        for (uint256 i; i < ps.length; i++) {
            Pos memory p = ps[i];
            uint160 a = TickMath.getSqrtPriceAtTick(p.lo); uint160 b = TickMath.getSqrtPriceAtTick(p.hi);
            (uint256 x,) = CanaryMath.holdings(p.L, a, b, sqrtR);
            val += CanaryMath.valueAtR(p.L, a, b, sqrtR);
            (, uint256 l0, uint256 l1) = manager.getPositionInfo(pid, address(this), p.lo, p.hi, bytes32(uint256(id)));
            (uint256 i0, uint256 i1) = manager.getFeeGrowthInside(pid, p.lo, p.hi);
            uint256 f0 = CanaryMath.feeOwed(p.L, i0, l0); uint256 f1 = CanaryMath.feeOwed(p.L, i1, l1);
            val += CanaryMath.toToken1(f0, sqrtR) + f1; ethVal += CanaryMath.toToken1(x + f0, sqrtR);
        }
    }
    function _nav(uint160 sqrtR) internal view returns (uint256 n) {
        for (uint8 id; id < count; id++) { (uint256 v,) = _sleeveVal(id, sqrtR); n += v; }
        n += CanaryMath.toToken1(IERC20Min(Currency.unwrap(key.currency0)).balanceOf(address(this)), sqrtR);
        n += IERC20Min(Currency.unwrap(key.currency1)).balanceOf(address(this)) - totalBond;
    }
    function _twinVal(uint160 sqrtR) internal view returns (uint256 v, uint256 d) {
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(pid);
        (uint256 x,) = CanaryMath.holdings(TW_L, sqrtMin, sqrtMax, sqrtR);
        v = CanaryMath.valueAtR(TW_L, sqrtMin, sqrtMax, sqrtR);
        uint256 f0 = CanaryMath.feeOwed(TW_L, g0, twG0); uint256 f1 = CanaryMath.feeOwed(TW_L, g1, twG1);
        v += CanaryMath.toToken1(f0, sqrtR) + f1;
        d = v == 0 ? 0 : FullMath.mulDiv(CanaryMath.toToken1(x + f0, sqrtR), WAD, v);
    }
    function _rtVal(uint8 id, uint160 sqrtR) internal view returns (uint256 v, uint256 d) {
        Sleeve storage s = sleeves[id];
        uint160 a = TickMath.getSqrtPriceAtTick(s.twLo); uint160 b = TickMath.getSqrtPriceAtTick(s.twHi);
        (uint256 x,) = CanaryMath.holdings(TW_L, a, b, sqrtR);
        v = CanaryMath.valueAtR(TW_L, a, b, sqrtR);
        // meter lanes are X96 and wrap mod 2^128: take the difference there, then scale to X128 for feeOwed
        (uint256 i0, uint256 i1) = meter.growthInTicks(pid, s.twLo, s.twHi);
        uint256 f0; uint256 f1;
        unchecked {
            f0 = CanaryMath.feeOwed(TW_L, ((i0 - s.twIn0) & type(uint128).max) << 32, 0);
            f1 = CanaryMath.feeOwed(TW_L, ((i1 - s.twIn1) & type(uint128).max) << 32, 0);
        }
        v += CanaryMath.toToken1(f0, sqrtR) + f1;
        d = v == 0 ? 0 : FullMath.mulDiv(CanaryMath.toToken1(x + f0, sqrtR), WAD, v);
    }
    /// @dev hedged segment return: (NAV1/NAV0 - 1) - delta0 * (R1/R0 - 1), delta fixed at the segment start.
    function _hed(uint256 navS, uint256 dS, uint256 navE, int256 ratio) internal pure returns (int256) {
        if (navS == 0) return 0;
        int256 ret = int256(FullMath.mulDiv(navE, WAD, navS)) - int256(WAD);
        return ret - int256(dS) * (ratio - int256(WAD)) / int256(WAD);
    }
    function _checkpoint(uint160 sqrtR) internal {
        uint256 r = FullMath.mulDiv(sqrtR, WAD, sqrtRS);
        int256 ratio = int256(r * r / WAD);
        (uint256 tv, uint256 td) = _twinVal(sqrtR);
        accT += _hed(twNavS, twdS, tv, ratio); if (twNavS > 0) accTR += int256(FullMath.mulDiv(tv, WAD, twNavS)) - int256(WAD); twNavS = tv; twdS = td;
        for (uint8 id; id < count; id++) {
            Sleeve storage s = sleeves[id];
            if (s.status == NONE) continue;
            (uint256 v, uint256 e) = _sleeveVal(id, sqrtR);
            s.accH += _hed(s.navS, s.dS, v, ratio);
            if (s.navS > 0) s.accR += int256(FullMath.mulDiv(v, WAD, s.navS)) - int256(WAD);
            s.navS = v; s.dS = v == 0 ? 0 : FullMath.mulDiv(e, WAD, v);
            (uint256 rv, uint256 rd) = _rtVal(id, sqrtR);
            s.accRT += _hed(s.rtS, s.rtdS, rv, ratio); s.rtS = rv; s.rtdS = rd;
        }
        sqrtRS = sqrtR;
    }
    function _resnap(uint160 sqrtR) internal {
        for (uint8 id; id < count; id++) {
            if (sleeves[id].status == NONE) continue;
            (uint256 v, uint256 e) = _sleeveVal(id, sqrtR);
            sleeves[id].navS = v; sleeves[id].dS = v == 0 ? 0 : FullMath.mulDiv(e, WAD, v);
            if (sleeves[id].navEpoch == 0) sleeves[id].navEpoch = v;
        }
    }

    // ================================================================== internals: unlock callback
    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        require(msg.sender == address(manager), ManagerOnly());
        (uint8 action, bytes memory data) = abi.decode(raw, (uint8, bytes));
        if (action == A_INTENT) _doIntent(data);
        else if (action == A_EXIT) _doExit(data);
        else if (action == A_REDUCE) _doReduce(data);
        return "";
    }
    function _doIntent(bytes memory data) internal {
        (uint8 id, Mod[] memory mods, SwapOp memory sw) = abi.decode(data, (uint8, Mod[], SwapOp));
        BalanceDelta total;
        for (uint256 i; i < mods.length; i++) {
            (BalanceDelta cd,) = manager.modifyLiquidity(key, ModifyLiquidityParams(mods[i].lo, mods[i].hi, int256(mods[i].dL), bytes32(uint256(id))), "");
            total = total + cd; _book(id, mods[i].lo, mods[i].hi, mods[i].dL);
        }
        if (sw.on) {
            BalanceDelta sd = manager.swap(key, SwapParams(sw.zeroForOne, -int256(uint256(sw.amountIn)), sw.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1), "");
            total = total + sd;
        }
        _settleNet(total);
    }
    function _doExit(bytes memory data) internal {
        (address to, uint256 sh, uint256 tot) = abi.decode(data, (address, uint256, uint256));
        BalanceDelta principal; BalanceDelta fees;
        for (uint8 id; id < count; id++) {
            Pos[] storage ps = pos[id];
            for (uint256 i; i < ps.length; i++) {
                uint128 dl = uint128(FullMath.mulDiv(ps[i].L, sh, tot));
                if (dl == 0) continue;
                (BalanceDelta cd, BalanceDelta fd) = manager.modifyLiquidity(key, ModifyLiquidityParams(ps[i].lo, ps[i].hi, -int256(uint256(dl)), bytes32(uint256(id))), "");
                principal = principal + (cd - fd); fees = fees + fd; ps[i].L -= dl;
            }
            _prune(id);
        }
        _takeTo(principal, to); _takeTo(fees, address(this));
    }
    function _doReduce(bytes memory data) internal {
        (uint8 id, uint256 fracWad) = abi.decode(data, (uint8, uint256));
        BalanceDelta total; Pos[] storage ps = pos[id];
        for (uint256 i; i < ps.length; i++) {
            uint128 dl = uint128(FullMath.mulDiv(ps[i].L, fracWad, WAD));
            if (dl == 0) continue;
            (BalanceDelta cd,) = manager.modifyLiquidity(key, ModifyLiquidityParams(ps[i].lo, ps[i].hi, -int256(uint256(dl)), bytes32(uint256(id))), "");
            total = total + cd; ps[i].L -= dl;
        }
        _prune(id); _settleNet(total);
    }
    function _book(uint8 id, int24 lo, int24 hi, int128 dL) internal {
        Pos[] storage ps = pos[id];
        for (uint256 i; i < ps.length; i++) {
            if (ps[i].lo == lo && ps[i].hi == hi) {
                if (dL >= 0) ps[i].L += uint128(dL); else { require(ps[i].L >= uint128(-dL), Book()); ps[i].L -= uint128(-dL); }
                if (ps[i].L == 0) { ps[i] = ps[ps.length - 1]; ps.pop(); }
                return;
            }
        }
        require(dL > 0 && ps.length < 6, BookNew());
        ps.push(Pos(lo, hi, uint128(dL)));
    }
    function _prune(uint8 id) internal {
        Pos[] storage ps = pos[id]; uint256 i;
        while (i < ps.length) { if (ps[i].L == 0) { ps[i] = ps[ps.length - 1]; ps.pop(); } else i++; }
    }
    function _settleNet(BalanceDelta d) internal {
        int128 a0 = d.amount0(); int128 a1 = d.amount1();
        if (a0 < 0) _pay(key.currency0, uint256(uint128(-a0))); else if (a0 > 0) manager.take(key.currency0, address(this), uint256(uint128(a0)));
        if (a1 < 0) _pay(key.currency1, uint256(uint128(-a1))); else if (a1 > 0) manager.take(key.currency1, address(this), uint256(uint128(a1)));
    }
    function _takeTo(BalanceDelta d, address to) internal {
        int128 a0 = d.amount0(); int128 a1 = d.amount1();
        if (a0 > 0) manager.take(key.currency0, to, uint256(uint128(a0)));
        if (a1 > 0) manager.take(key.currency1, to, uint256(uint128(a1)));
    }
    function _pay(Currency c, uint256 amt) internal {
        manager.sync(c); IERC20Min(Currency.unwrap(c)).transfer(address(manager), amt); manager.settle();
    }
    function _pull(Currency c, address from, uint256 amt) internal {
        if (amt > 0) require(IERC20Min(Currency.unwrap(c)).transferFrom(from, address(this), amt), PullFailed());
    }
}
