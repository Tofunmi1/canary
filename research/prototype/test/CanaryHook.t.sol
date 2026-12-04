// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, Vm, console2} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolManager} from "v4-core/PoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolModifyLiquidityTest} from "v4-core/test/PoolModifyLiquidityTest.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {PoolDonateTest} from "v4-core/test/PoolDonateTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {CanaryHook, CanaryParams, IRefOracle} from "../src/CanaryHook.sol";
import {ICanaryMeter, Pos} from "../src/interfaces/ICanaryMeter.sol";

contract MockOracle is IRefOracle {
    uint160 public s; uint256 public t; bool public bad;
    function set(uint160 _s) external { s = _s; t = block.timestamp; }
    function setBad(bool b) external { bad = b; }
    function latest() external view returns (uint160, uint256) { require(!bad, "oracle down"); return (s, t); }
}

abstract contract CanaryHookBase is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    IPoolManager manager; PoolSwapTest sw; PoolModifyLiquidityTest lm; PoolDonateTest dn;
    MockERC20 t0; MockERC20 t1; MockOracle oracle; CanaryHook hook; PoolKey key; PoolId pid; address meter;
    uint256 constant PK_INC = 0xA11CE; uint256 constant PK_A = 0xB0B; uint256 constant PK_B = 0xCA401; uint256 constant PK_C = 0xD00D;
    address inc; address curA; address curB; address curC;
    int24 constant SP = 60;
    uint256 T = 1_700_000_000;   // test clock: vm.warp(block.timestamp + x) can be cached by via-ir, so keep our own
    function _warp(uint256 dt) internal { T += dt; vm.warp(T); }
    uint256 BN = 100;            // same for block numbers
    function _roll() internal { BN += 1; vm.roll(BN); }

    function _rawFloor() internal view virtual returns (uint256) { return 1e18; }   // gate off by default (floor 100%)
    function _stressBudget() internal view virtual returns (uint256) { return 0; }

    function setUp() public {
        vm.warp(T); vm.roll(BN);
        manager = IPoolManager(address(new PoolManager(address(this))));
        sw = new PoolSwapTest(manager); lm = new PoolModifyLiquidityTest(manager); dn = new PoolDonateTest(manager);
        MockERC20 a = new MockERC20("A", "A", 18); MockERC20 b = new MockERC20("B", "B", 18);
        (t0, t1) = address(a) < address(b) ? (a, b) : (b, a);
        t0.mint(address(this), 1e30); t1.mint(address(this), 1e30);
        oracle = new MockOracle(); oracle.set(uint160(1 << 96));
        CanaryParams memory p = CanaryParams({
            epochLen: 1 days, b: 2e15, lambda: 1e18, w0: 1e16, mCap: 3e18, promoEpochs: 1, notice: 1 days, maxDev: 2e16,
            leakInc: 2e16, leakCand: 1e16, lossLimit: 2e16, stopLoss: 1e16, phi: 2e17, rawFloor: _rawFloor(), minBond: 10e18, maxOracleAge: 1 hours, stressGap: 2e17, stressBudget: _stressBudget()
        });
        // the meter is built with solc 0.8.38 and this file with 0.8.26 (it imports PoolManager), so deploy it from its artifact:
        // 60-tick buckets (= tick spacing, so every twin range used here is whole buckets), 512 buckets, 10-tick passages,
        // blocked layout without block sums or capacity layer (the cheap swap path)
        meter = deployCode("out/CanaryMeter.sol/CanaryMeter.json", abi.encode(manager, int24(60), uint256(512), uint24(10), false, false, false));
        address hookAddr = address(uint160(Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_DONATE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG) ^ (uint160(0x4444) << 144));
        deployCodeTo("CanaryHook.sol:CanaryHook:0.8.26", abi.encode(manager, address(oracle), address(this), p, meter), hookAddr);
        hook = CanaryHook(hookAddr);
        key = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), 3000, SP, IHooks(hookAddr)); pid = key.toId();
        manager.initialize(key, uint160(1 << 96));
        t0.approve(address(hook), type(uint256).max); t1.approve(address(hook), type(uint256).max);
        t0.approve(address(sw), type(uint256).max); t1.approve(address(sw), type(uint256).max);
        t0.approve(address(lm), type(uint256).max); t1.approve(address(lm), type(uint256).max);
        t0.approve(address(dn), type(uint256).max); t1.approve(address(dn), type(uint256).max);
        inc = vm.addr(PK_INC); curA = vm.addr(PK_A); curB = vm.addr(PK_B); curC = vm.addr(PK_C);
        hook.initialize(key, inc, -6000, 6000);
        _roll();
        hook.deposit(1000e18, 1000e18, address(this));
    }

    // ------------------------------------------------------------------ helpers
    function _spot() internal view returns (uint160 s) { (s,,,) = manager.getSlot0(pid); }
    function _sync() internal { oracle.set(_spot()); }
    function _intent(uint256 pk, uint8 sleeve, int24 lo, int24 hi, int128 dL, uint256 maxLeak) internal view returns (CanaryHook.Intent memory it, CanaryHook.Mod[] memory mods, CanaryHook.SwapOp memory so, bytes memory sig) {
        mods = new CanaryHook.Mod[](1); mods[0] = CanaryHook.Mod(lo, hi, dL);
        return _intentMods(pk, sleeve, mods, maxLeak);
    }
    function _intentMods(uint256 pk, uint8 sleeve, CanaryHook.Mod[] memory mods, uint256 maxLeak) internal view returns (CanaryHook.Intent memory it, CanaryHook.Mod[] memory m, CanaryHook.SwapOp memory so, bytes memory sig) {
        m = mods; so = CanaryHook.SwapOp(false, false, 0);
        it = CanaryHook.Intent(sleeve, _nonce(sleeve), block.timestamp + 1 hours, maxLeak, keccak256(abi.encode(m, so)));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, hook.intentDigest(it)); sig = abi.encodePacked(r, s, v);
    }
    mapping(uint8 => uint256) nonces;
    function _nonce(uint8 s) internal view returns (uint256) { return nonces[s]; }
    function _exec(uint256 pk, uint8 sleeve, int24 lo, int24 hi, int128 dL, uint256 maxLeak) internal {
        (CanaryHook.Intent memory it, CanaryHook.Mod[] memory m, CanaryHook.SwapOp memory so, bytes memory sig) = _intent(pk, sleeve, lo, hi, dL, maxLeak);
        hook.executeIntent(it, m, so, sig); nonces[sleeve]++;
    }
    function _recentre(uint256 pk, uint8 sleeve, int24 oldLo, int24 oldHi, int128 oldL, int24 newLo, int24 newHi, int128 newL) internal {
        CanaryHook.Mod[] memory mods = new CanaryHook.Mod[](2);
        mods[0] = CanaryHook.Mod(oldLo, oldHi, -oldL); mods[1] = CanaryHook.Mod(newLo, newHi, newL);
        (CanaryHook.Intent memory it, CanaryHook.Mod[] memory m, CanaryHook.SwapOp memory so, bytes memory sig) = _intentMods(pk, sleeve, mods, 1e16);
        hook.executeIntent(it, m, so, sig); nonces[sleeve]++;
    }
    function _trade(uint256 rounds, uint256 base, uint256 extraUp, bool up) internal {
        for (uint256 i; i < rounds; i++) {
            if (up) { _swap(false, base + extraUp); _swap(true, base); } else { _swap(true, base + extraUp); _swap(false, base); }
        }
        _roll(); _sync();
    }
    function _swap(bool zf, uint256 amt) internal {
        sw.swap(key, SwapParams(zf, -int256(amt), zf ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1), PoolSwapTest.TestSettings(false, false), "");
    }
    function _tick() internal view returns (int24 t) { (, t,,) = manager.getSlot0(pid); }
    function _register(address cur, int24 lo, int24 hi) internal returns (uint8 id) { id = hook.registerCandidate(cur, lo, hi, 10e18); }
    function _floor(int24 t) internal pure returns (int24) { int24 r = t % SP; if (r < 0) r += SP; return t - r; }

    // ------------------------------------------------------------------ 1. the pool is curated, donation-proof, correctly flagged
}

contract CanaryHookTest is CanaryHookBase {
    function test_pool_is_curated_and_donation_proof() public {
        uint160 flags = Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_DONATE_FLAG;
        assertEq(uint160(address(hook)) & Hooks.ALL_HOOK_MASK, flags, "address flags match permissions");
        vm.expectRevert(); lm.modifyLiquidity(key, ModifyLiquidityParams(-600, 600, 1e18, 0), "");
        vm.expectRevert(); dn.donate(key, 1e18, 1e18, "");
    }

    // ------------------------------------------------------------------ 2. exit in kind works with a dead oracle, even mid-position
    function test_twins_read_the_meter_and_must_sit_on_its_grid() public {
        // a twin range that is not whole 60-tick meter buckets is refused (no probe positions any more)
        vm.expectRevert(CanaryHook.TwinOffGrid.selector);
        hook.registerCandidate(curA, -310, 300, 10e18);
        // swaps through the hook are metered: the incumbent twin's range accrues fee growth
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16); // the incumbent puts the deposit to work
        (uint256 g0a, uint256 g1a) = ICanaryMeter(meter).growthInTicks(pid, -6000, 6000);
        for (uint256 i; i < 4; ++i) { _roll(); _swap(i % 2 == 0, 5e18); }
        (uint256 g0b, uint256 g1b) = ICanaryMeter(meter).growthInTicks(pid, -6000, 6000);
        assertGt(g0b - g0a, 0); assertGt(g1b - g1a, 0); // exactness against v4 is tested in Meter.t.sol
    }

    function _swapOn(PoolKey memory k, bool zf, uint256 amt) internal returns (uint256 g) {
        _roll();
        g = gasleft();
        sw.swap(k, SwapParams(zf, -int256(amt), zf ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1), PoolSwapTest.TestSettings(false, false), "");
        g -= gasleft();
    }

    /// run with --isolate: each swap is its own transaction in a new block, as on chain
    function test_gas_swap_overhead_through_canary() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        PoolKey memory plain = PoolKey(key.currency0, key.currency1, 3000, SP, IHooks(address(0)));
        manager.initialize(plain, uint160(1 << 96));
        lm.modifyLiquidity(plain, ModifyLiquidityParams(-6000, 6000, 1500e18, 0), "");
        // both pools to about tick 30 (inside one 60-tick meter bucket), then touch both directions
        _swapOn(key, false, 2.25e18); _swapOn(plain, false, 2.25e18);
        _swapOn(key, true, 1e17); _swapOn(plain, true, 1e17);
        uint256 h = _swapOn(key, false, 1e17); uint256 g = _swapOn(plain, false, 1e17);
        console2.log("plain swap (no hook)", g);
        console2.log("CanaryHook + meter module, one-bucket swap overhead", h - g);
        h = _swapOn(key, true, 2e19); g = _swapOn(plain, true, 2e19); // about -270 ticks: crosses 5 buckets
        console2.log("CanaryHook + meter module, 5-bucket crossing overhead", h - g);
    }

    function test_exit_in_kind_needs_no_oracle() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        assertEq(hook.positionCount(0), 1);
        uint256 navBefore = hook.navAtRef();
        _warp(30 days);                    // oracle now stale: deposits and intents revert ...
        vm.expectRevert(CanaryHook.StaleReference.selector); hook.navAtRef();
        uint256 s = hook.shares(address(this));
        uint256 b0 = t0.balanceOf(address(this)); uint256 b1 = t1.balanceOf(address(this));
        hook.exit(s, address(this));                           // ... but exit does not
        uint256 got0 = t0.balanceOf(address(this)) - b0; uint256 got1 = t1.balanceOf(address(this)) - b1;
        assertApproxEqAbs(got0 + got1, navBefore, 1e10, "everything returned in kind at price 1");
        assertEq(hook.totalShares(), 0); assertEq(hook.positionCount(0), 0);
    }

    // ------------------------------------------------------------------ 3. value check: honest passes, manipulated or leaking reverts
    function test_intent_value_check() public {
        // honest intent: leak ~ 0, receipt emitted
        vm.expectEmit(true, true, false, false); emit CanaryHook.Receipt(0, inc, 0, 0, 0, 0);
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        // a wrong signer is rejected
        (CanaryHook.Intent memory it, CanaryHook.Mod[] memory m, CanaryHook.SwapOp memory so, bytes memory sig) = _intent(PK_A, 0, -600, 600, 1e18, 1e16);
        vm.expectRevert(CanaryHook.BadSigner.selector); hook.executeIntent(it, m, so, sig);
        // replayed nonce is rejected
        (it, m, so, sig) = _intent(PK_INC, 0, -6000, 6000, 1e18, 1e16);
        hook.executeIntent(it, m, so, sig); nonces[0]++;
        vm.expectRevert(CanaryHook.BadIntent.selector); hook.executeIntent(it, m, so, sig);
        // spot manipulated away from the reference (oracle NOT synced): intent reverts
        _swap(false, 60e18);
        (it, m, so, sig) = _intent(PK_INC, 0, -6000, 6000, 1e18, 1e16);
        vm.expectRevert(CanaryHook.SpotFarFromReference.selector); hook.executeIntent(it, m, so, sig);
        // sync back and run a value-destroying swap leg: leak above the signed limit reverts
        _swap(true, 60e18); _sync();
        CanaryHook.Mod[] memory none = new CanaryHook.Mod[](0);
        CanaryHook.SwapOp memory bad = CanaryHook.SwapOp(true, true, 120e18);
        CanaryHook.Intent memory it2 = CanaryHook.Intent(0, nonces[0], block.timestamp + 1 hours, 1e14, keccak256(abi.encode(none, bad)));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(PK_INC, hook.intentDigest(it2));
        vm.expectRevert(CanaryHook.LeakOverSigned.selector); hook.executeIntent(it2, none, bad, abi.encodePacked(r, s, v));
    }

    // ------------------------------------------------------------------ 4. a candidate starts at 1% and cannot exceed its cap
    function test_candidate_cap() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint8 a = _register(curA, -300, 300);
        assertEq(a, 1);
        assertEq(hook.weightWad(1), 1e16, "starts at w0 = 1%");
        (CanaryHook.Intent memory it, CanaryHook.Mod[] memory m, CanaryHook.SwapOp memory so, bytes memory sig) = _intent(PK_A, 1, -300, 300, 1000e18, 1e16);
        vm.expectRevert(CanaryHook.OverCapacity.selector); hook.executeIntent(it, m, so, sig);
        _exec(PK_A, 1, -300, 300, 300e18, 1e16);
        uint256 v = hook.sleeveValueAtRef(1); uint256 nav = hook.navAtRef();
        console2.log("candidate value / vault nav (wad)", v * 1e18 / nav);
        assertLe(v, nav / 100 + 1e12);
        // isolation: a candidate cannot touch the incumbent's position (salts differ): burning it reverts in the book
        CanaryHook.Mod[] memory steal = new CanaryHook.Mod[](1); steal[0] = CanaryHook.Mod(-6000, 6000, -1);
        (it, m, so, sig) = _intentMods(PK_A, 1, steal, 1e16);
        vm.expectRevert(); hook.executeIntent(it, m, so, sig);
    }

    // ------------------------------------------------------------------ 5. full scenario: skilled re-ranger vs static (= its twin) vs incumbent
    function test_epochs_capacity_fee_and_promotion() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint8 a = _register(curA, -300, 300);   // re-ranges with the price
        uint8 b = _register(curB, -300, 300);   // static, identical to its twin
        _exec(PK_A, a, -300, 300, 200e18, 1e16);
        _exec(PK_B, b, -300, 300, 200e18, 1e16);
        int24 aLo = -300; int24 aHi = 300;
        uint256 wA; uint256 wB;
        for (uint256 e; e < 6; e++) {
            _trade(20, 3e18, 3e17, true);                           // volume with an upward drift
            _warp(1 days); _sync();
            int24 c = _floor(_tick());
            // A re-centres on the price (same width, same liquidity)
            if (c - 300 != aLo) {
                _recentre(PK_A, a, aLo, aHi, 200e18, c - 300, c + 300, 200e18); aLo = c - 300; aHi = c + 300;
            }
            hook.settleEpoch();
            (, , , wA, , , ) = hook.sleeveInfo(a); (, , , wB, , , ) = hook.sleeveInfo(b);
            console2.log("epoch", e); console2.log("  wealth A", wA); console2.log("  wealth B", wB);
        }
        // B is its own twin: no edge, essentially no change in wealth and no fee
        assertApproxEqAbs(wB, 1e18, 1e16, "static strategy = its twin earns nothing");
        (, , , , , int256 gB, ) = hook.sleeveInfo(b); (, , , , , int256 gA, ) = hook.sleeveInfo(a);
        console2.log("cum gain A (token1 wei)", uint256(gA > 0 ? gA : -gA)); console2.log("cum gain B (token1 wei)", uint256(gB > 0 ? gB : -gB));
        console2.log("fee shares A", hook.shares(curA)); console2.log("fee shares B", hook.shares(curB));
        assertGt(hook.shares(curA), 1e12, "skilled curator is paid");
        assertLt(hook.shares(curB), hook.shares(curA) / 1000, "static curator (= its twin) is paid ~nothing");
        assertLt(hook.shares(inc), hook.shares(curA), "incumbent beating only passive earns less than the winner");
    }

    // ------------------------------------------------------------------ 6. promotion by re-keying authority, no liquidity moves, exit still works
    function test_promotion_rekeys_authority_without_moving_liquidity() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint8 a = _register(curA, -300, 300);
        _exec(PK_A, a, -300, 300, 200e18, 1e16);
        int24 aLo = -300; int24 aHi = 300;
        for (uint256 e; e < 9; e++) {
            _trade(20, 3e18, 3e17, true);
            _warp(1 days); _sync();
            int24 c = _floor(_tick());
            if (c - 300 != aLo) { _recentre(PK_A, a, aLo, aHi, 200e18, c - 300, c + 300, 200e18); aLo = c - 300; aHi = c + 300; }
            hook.settleEpoch();
            (, , , uint256 w, uint32 atCap, , ) = hook.sleeveInfo(a);
            if (atCap >= 1) { console2.log("reached the cap at epoch", e); console2.log("wealth", w); break; }
        }
        (, , , uint256 wA, uint32 capEpochs, , ) = hook.sleeveInfo(a);
        assertEq(wA, 3e18, "wealth capped at M"); assertGe(capEpochs, 1);
        assertEq(hook.weightWad(a), 3e16, "weight = w0 * M = 3%");
        hook.announcePromotion(a);
        vm.expectRevert(CanaryHook.NotReady.selector); hook.promote(a);                 // notice period must pass
        _warp(1 days); _sync();
        uint256 posA = hook.positionCount(a); uint256 pos0 = hook.positionCount(0); uint256 navBefore = hook.navAtRef();
        hook.promote(a);
        assertEq(hook.incumbent(), a, "authority re-keyed");
        assertEq(hook.positionCount(a), posA); assertEq(hook.positionCount(0), pos0);   // no liquidity moved
        assertApproxEqAbs(hook.navAtRef(), navBefore, 1, "promotion changes no value");
        assertEq(hook.weightWad(0), 1e16, "old incumbent re-enters as a 1% candidate");
        assertEq(hook.weightWad(a), 1e18 - 1e16, "new incumbent holds the rest");
        // exit is still available
        uint256 sh = hook.shares(address(this)); hook.exit(sh / 2, address(this));
    }

    // ------------------------------------------------------------------ 7. a loss-making candidate is frozen, its bond slashed, and it can be deleveraged by anyone
    function test_loss_freezes_slashes_and_deleverages() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint8 c = _register(curC, -300, 300);
        _exec(PK_C, c, -300, 300, 300e18, 1e16);
        uint256 bondBefore = hook.totalBond(); assertEq(bondBefore, 10e18);
        _swap(true, 55e18);                                      // price falls about 3%: the range converts to the falling token
        _roll(); _warp(1 days); _sync();
        hook.settleEpoch();
        (, uint8 status, uint256 bond, , , , ) = hook.sleeveInfo(c);
        assertEq(status, 2, "frozen"); assertEq(bond, 0, "bond slashed"); assertEq(hook.totalBond(), 0);
        assertEq(hook.weightWad(c), 0, "no capital allowed");
        (CanaryHook.Intent memory it, CanaryHook.Mod[] memory m, CanaryHook.SwapOp memory so, bytes memory sig) = _intent(PK_C, c, -300, 300, 1e18, 1e16);
        vm.expectRevert(CanaryHook.BadIntent.selector); hook.executeIntent(it, m, so, sig);       // frozen curator cannot act
        hook.forceDeleverage(c);                                  // anyone can pull its capital back to idle
        assertEq(hook.positionCount(c), 0); assertEq(hook.sleeveValueAtRef(c), 0);
        uint256 sh = hook.shares(address(this)); hook.exit(sh, address(this));       // depositors can still leave
    }

    // ------------------------------------------------------------------ 7b. repairs from the replay research
    event EpochSettled(uint256 indexed epoch, uint8 indexed sleeve, int256 excessWad, int256 scoreWad, uint256 wealthWad, int256 gainToken1, uint256 feeShares);

    /// a loss beyond the stop: anyone can withdraw the sleeve, its sub-epoch is scored, its wealth is cut, no swap is made
    function test_stop_withdraws_scores_and_cuts_wealth() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint8 c = _register(curC, -300, 300);
        _exec(PK_C, c, -300, 300, 300e18, 1e16);
        (, , , uint256 w0, , , ) = hook.sleeveInfo(c);
        vm.expectRevert(CanaryHook.StopNotHit.selector); hook.stopSleeve(c);        // nothing lost yet
        _swap(true, 55e18);                                       // price falls about 3%: the range converts to the falling token
        _roll(); _sync();
        vm.recordLogs();
        hook.stopSleeve(c);
        (, uint8 status, uint256 bond, uint256 w1, , , ) = hook.sleeveInfo(c);
        assertEq(hook.positionCount(c), 0, "withdrawn");
        assertEq(hook.sleeveValueAtRef(c), 0);
        assertLt(w1, w0, "wealth cut by the loss");
        assertEq(status, 2, "the same close also applies the raw-loss freeze (a 3% loss is past lossLimit)"); assertEq(bond, 0, "and slashes the bond");
        Vm.Log[] memory logs = vm.getRecordedLogs(); bool saw;
        for (uint256 i; i < logs.length; i++) if (logs[i].topics[0] == EpochSettled.selector) {
            (int256 e,,,,) = abi.decode(logs[i].data, (int256, int256, uint256, int256, uint256)); assertLe(e, -1e16, "excess below the stop"); saw = true;
        }
        assertTrue(saw, "sub-epoch scored");
        vm.expectRevert(CanaryHook.NotCandidate.selector); hook.stopSleeve(c);      // frozen: no longer an active candidate
    }
    function test_stop_is_for_candidates_and_works_off_the_reference() public {
        vm.expectRevert(CanaryHook.NotCandidate.selector); hook.stopSleeve(0);
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint8 c = _register(curC, -300, 300);
        _exec(PK_C, c, -300, 300, 300e18, 1e16);
        _swap(true, 55e18); _roll(); _sync();
        // a pool far off the reference blocks intents and deposits (spot guard) but must not block the stop: it only withdraws
        oracle.set(uint160(uint256(_spot()) * 11 / 10));
        vm.expectRevert(CanaryHook.SpotFarFromReference.selector); hook.deposit(1e18, 1e18, address(this));
        _sync(); hook.stopSleeve(c);
    }
    /// each new oracle round is a scoring checkpoint, taken by the first swap after it; a broken or stale oracle never blocks swaps
    function test_swap_checkpoints_on_new_oracle_round_and_is_never_blocked() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint160 before_ = hook.lastCheckpointRef();
        _roll(); _swap(false, 5e18); uint160 spot1 = _spot();
        assertEq(hook.lastCheckpointRef(), before_, "no new round, no checkpoint");
        _warp(30); oracle.set(spot1);                              // a new round at the current price
        _roll(); _swap(true, 3e18);
        assertEq(hook.lastCheckpointRef(), spot1, "first swap after the round checkpoints at its price");
        _roll(); _swap(false, 3e18);
        assertEq(hook.lastCheckpointRef(), spot1, "the same round is not checkpointed twice");
        oracle.setBad(true); _roll(); _swap(true, 1e18);           // oracle reverts: the swap still goes through
        oracle.setBad(false); _warp(2 hours); _roll(); _swap(false, 1e18);   // oracle stale beyond maxOracleAge: also fine
        assertEq(hook.lastCheckpointRef(), spot1);
    }
    /// gas of the checkpoint swap (run with --isolate for per-transaction numbers)
    function test_gas_checkpoint_swap() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint8 a = _register(curA, -300, 300); _exec(PK_A, a, -300, 300, 100e18, 1e16);
        _roll(); _swap(false, 1e18); _roll(); _swap(true, 1e18);
        _roll(); uint256 g = gasleft(); _swap(false, 1e18); uint256 plain = g - gasleft();
        _warp(30); oracle.set(_spot()); _roll(); g = gasleft(); _swap(true, 1e18); uint256 chk = g - gasleft();
        console2.log("swap without a new oracle round", plain); console2.log("swap that takes the checkpoint (2 sleeves)", chk);
    }
    /// the settle loop used to reset the incumbent's score before candidates were compared with it
    function test_candidate_that_only_matches_the_incumbent_earns_nothing() public {
        _exec(PK_INC, 0, -300, 300, 1500e18, 1e16);                 // a narrow incumbent that earns well
        uint8 b = hook.registerCandidate(curB, -6000, 6000, 10e18); // candidate declares a weak twin (full range) ...
        _exec(PK_B, b, -300, 300, 200e18, 1e16);                    // ... but holds the incumbent's exact range
        _trade(15, 3e18, 3e17, true); _warp(1 days); _sync();
        vm.recordLogs(); hook.settleEpoch();
        Vm.Log[] memory logs = vm.getRecordedLogs(); int256 eInc; int256 eB; bool hi; bool hb;
        for (uint256 i; i < logs.length; i++) if (logs[i].topics[0] == EpochSettled.selector) {
            (int256 e,,,,) = abi.decode(logs[i].data, (int256, int256, uint256, int256, uint256));
            if (uint256(logs[i].topics[2]) == 0) { eInc = e; hi = true; } else if (uint256(logs[i].topics[2]) == b) { eB = e; hb = true; }
        }
        assertTrue(hi && hb);
        console2.log("incumbent excess over the twins (wad)", uint256(eInc > 0 ? eInc : -eInc)); console2.log("candidate excess (wad)", uint256(eB > 0 ? eB : -eB));
        assertGt(eInc, 1e12, "premise: the narrow range beats the weak twins");
        assertLt(eB, eInc / 10 + 1e12, "a candidate that only matches the incumbent is not credited for beating the twins");
        (, , , uint256 wB, , , ) = hook.sleeveInfo(b); assertApproxEqAbs(wB, 1e18, 5e16);
    }

    // ------------------------------------------------------------------ 8. deposit guards
    function test_deposit_guards() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        _roll();
        _swap(false, 1e18);                                       // swap in this block
        vm.expectRevert(CanaryHook.SameBlockSwap.selector); hook.deposit(1e18, 1e18, address(this));
        _roll();
        _swap(false, 80e18);                                      // spot moves away from the (unsynced) reference
        _roll();
        vm.expectRevert(CanaryHook.SpotFarFromReference.selector); hook.deposit(1e18, 1e18, address(this));
        _sync(); hook.deposit(1e18, 1e18, address(this));        // works once the reference catches up
    }
}

/// @notice A candidate's weight is capped so that a 20% price gap costs the pool at most the stress budget.
contract CanaryStressCapTest is CanaryHookBase {
    function _stressBudget() internal pure override returns (uint256) { return 4e14; }   // 0.04% of NAV in a 20% gap

    function test_tight_candidate_is_capped_wide_is_not() public {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint8 tight = _register(curA, -60, 60);
        uint8 wide = _register(curB, -6000, 6000);
        _exec(PK_A, tight, -60, 60, 5e18, 1e16);
        _exec(PK_B, wide, -6000, 6000, 20e18, 1e16);
        hook.poke();
        uint256 wt = hook.weightWad(tight); uint256 ww = hook.weightWad(wide);
        console2.log("tight weight (wad)", wt); console2.log("wide weight (wad)", ww);
        assertLt(wt, 1e16 / 2, "a one-bucket-wide candidate is held below half of w0");
        assertEq(ww, 1e16, "a full-range-like candidate keeps w0");
        // the cap holds: weight times the stress loss of its positions does not exceed the budget
        Pos[] memory ps = new Pos[](1); ps[0] = Pos(-60, 60, 1e18);
        uint256 loss = ICanaryMeter(address(meter)).gapLoss(ps, uint160(1 << 96), 1095445115010332226, 894427190999915878, 2e17);
        console2.log("tight stress loss (wad)", loss);
        assertGt(loss, 8e16, "a one-bucket range loses about 9% of its value in a 20% gap");
        assertApproxEqRel(wt, 4e14 * 1e18 / loss, 2e16, "weight = budget / stress loss");
        // the incumbent receives the freed weight
        assertEq(hook.weightWad(0), 1e18 - wt - ww);
    }
}

/// @notice Dual gate: with rawFloor = 0 a winner whose raw return trails the twin's gets no promotion credit; with the gate off it does.
abstract contract CanaryGateBase is CanaryHookBase {
    function _twinRawBump() internal pure virtual returns (int256) { return 0; }
    function _runWinner(bool up) internal returns (uint32 atCap, uint256 wA) {
        _exec(PK_INC, 0, -6000, 6000, 1500e18, 1e16);
        uint8 a = _register(curA, -300, 300);
        _exec(PK_A, a, -300, 300, 200e18, 1e16);
        int24 aLo = -300; int24 aHi = 300;
        for (uint256 e; e < 9; e++) {
            _trade(20, 3e18, 3e17, up);
            _warp(1 days); _sync();
            int24 c = _floor(_tick());
            if (c - 300 != aLo) { _recentre(PK_A, a, aLo, aHi, 200e18, c - 300, c + 300, 200e18); aLo = c - 300; aHi = c + 300; }
            if (_twinRawBump() != 0) vm.store(address(hook), bytes32(uint256(98)), bytes32(uint256(int256(uint256(vm.load(address(hook), bytes32(uint256(98))))) + _twinRawBump())));   // accTR
            hook.settleEpoch();
            (, , , wA, atCap, , ) = hook.sleeveInfo(a);
            if (atCap >= 1) break;
        }
    }
}

contract CanaryGateOffTest is CanaryGateBase {
    function test_gate_off_winner_reaches_the_cap_and_earns_credit() public {
        (uint32 atCap, uint256 w) = _runWinner(true);
        assertEq(w, 3e18); assertGe(atCap, 1);
    }
}

contract CanaryGateOnTest is CanaryGateBase {
    function _rawFloor() internal pure override returns (uint256) { return 0; }
    function test_gate_on_passes_a_raw_winner() public {
        (uint32 atCap, uint256 w) = _runWinner(true);
        assertEq(w, 3e18); assertGe(atCap, 1, "raw not behind the twin: credit");
    }
}

/// @dev the twin's raw accumulator is pushed up 5% before every settle: the sleeve wins on the hedged score but its raw return lags
/// the twin's, so with the gate on it reaches the wealth cap and earns no promotion credit.
contract CanaryGateLaggardTest is CanaryGateBase {
    function _rawFloor() internal pure override returns (uint256) { return 0; }
    function _twinRawBump() internal pure override returns (int256) { return 5e16; }
    function test_gate_on_laggard_gets_no_credit() public {
        (uint32 atCap, uint256 w) = _runWinner(true);
        assertEq(w, 3e18, "still wins on the hedged score and reaches the cap");
        assertEq(atCap, 0, "raw behind the twin: no promotion credit");
    }
}
