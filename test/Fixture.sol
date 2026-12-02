// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {PoolModifyLiquidityTest} from "v4-core/test/PoolModifyLiquidityTest.sol";

import {CanaryHook} from "../src/CanaryHook.sol";
import {LogicBooks} from "../src/LogicBooks.sol";
import {LogicSleeves} from "../src/LogicSleeves.sol";
import {LogicScore} from "../src/LogicScore.sol";
import {LogicOutside} from "../src/LogicOutside.sol";
import {BatchStrategy} from "../src/periphery/BatchStrategy.sol";
import {ICanary} from "../src/interfaces/ICanary.sol";
import {IRefOracle} from "../src/interfaces/IRefOracle.sol";
import {Liq} from "../src/lib/Liq.sol";
import "../src/lib/Types.sol";

contract Tok {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    function mint(address to, uint256 a) external { balanceOf[to] += a; }
    function approve(address s, uint256 a) external returns (bool) { allowance[msg.sender][s] = a; return true; }
    function transfer(address to, uint256 a) external returns (bool) { balanceOf[msg.sender] -= a; balanceOf[to] += a; return true; }
    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a; balanceOf[f] -= a; balanceOf[to] += a; return true;
    }
}

contract MockOracle is IRefOracle {
    uint160 public p;
    uint256 public t;
    bool public broken;
    function set(uint160 p_) external { p = p_; t = block.timestamp; }
    function setAt(uint160 p_, uint256 t_) external { p = p_; t = t_; }
    function setBroken(bool b) external { broken = b; }
    function latest() external view returns (uint160, uint256) {
        require(!broken, "feed down");
        return (p, t);
    }
}

// real PoolManager, the hook at an address with the right bits, the batch strategy, a mock feed
abstract contract Fixture is Test {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 constant WAD = 1e18;
    uint160 constant SQRT_1 = 79228162514264337593543950336;
    address constant HOOK = address(0xCA0000E0); // beforeSwap + afterSwap + beforeDonate
    uint256 constant MIN_BOND = 1e17;

    // what a test strategy needs to know
    struct Ctx {
        ICanary c;
        IPoolManager m;
        Currency c0;
        Currency c1;
    }

    IPoolManager manager;
    PoolSwapTest swapRouter;
    PoolModifyLiquidityTest lpRouter;
    MockOracle oracle;
    Tok t0;
    Tok t1;
    PoolKey key;
    CanaryHook hook;
    ICanary c; // same address, full surface
    BatchStrategy batch;

    function setUp() public virtual {
        vm.warp(100 days);
        manager = IPoolManager(vm.deployCode("out/PoolManager.sol/PoolManager.json", abi.encode(address(this))));
        swapRouter = new PoolSwapTest(manager);
        lpRouter = new PoolModifyLiquidityTest(manager);
        Tok a = new Tok();
        Tok b = new Tok();
        (t0, t1) = address(a) < address(b) ? (a, b) : (b, a);
        key = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), LPFeeLibrary.DYNAMIC_FEE_FLAG, 60, IHooks(HOOK));
        oracle = new MockOracle();
        oracle.set(SQRT_1);
        _deployHook(_cfg());
        manager.initialize(key, SQRT_1);
        hook.syncBaseFee();
        _fundUser(address(this));
        t0.approve(address(swapRouter), type(uint256).max);
        t1.approve(address(swapRouter), type(uint256).max);
        t0.approve(address(lpRouter), type(uint256).max);
        t1.approve(address(lpRouter), type(uint256).max);
        lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-887220, 887220, 1e22, 0), "");
        batch = new BatchStrategy(c);
    }

    function _deployHook(Config memory cfg) internal {
        int24 sp = key.tickSpacing;
        address b = address(new LogicBooks(manager, key.currency0, key.currency1, key.fee, sp, oracle, address(this), cfg));
        address s = address(new LogicSleeves(manager, key.currency0, key.currency1, key.fee, sp, oracle, address(this), cfg));
        address r = address(new LogicScore(manager, key.currency0, key.currency1, key.fee, sp, oracle, address(this), cfg));
        address o = address(new LogicOutside(manager, key.currency0, key.currency1, key.fee, sp, oracle, address(this), cfg));
        deployCodeTo(
            "CanaryHook.sol:CanaryHook",
            abi.encode(manager, key.currency0, key.currency1, key.fee, sp, oracle, address(this), cfg, b, s, r, o),
            HOOK
        );
        hook = CanaryHook(HOOK);
        c = ICanary(HOOK);
    }

    function _cfg() internal pure virtual returns (Config memory) {
        return Config({
            w0: 1e16, mCap: 50e18, b: 5e15, stressShare: 5e14,
            sqUp: 1095445115010332226, sqDn: 894427190999915879,
            maxAge: 2 hours, tau: 2e16, freezeAfter: 1 hours,
            minBond: MIN_BOND, leak: 1e16, bondNotice: 1 days,
            pokeGate: 0, pokeBackstop: 6 hours, pokeCooldown: 5 minutes, pokeRewardBps: 800,
            feePhi: 2e17, vestSecs: 21 days, sessionDev: 1e16,
            baseFee: 3000, capFee: 10000, alpha: 5e17,
            behindPerYear: 2e16, behindWindow: 30 days,
            runLossPerDay: type(uint256).max, // off, most tests trade far harder than a real day
            marginMaxS2: 0, // off by default: a fixture opens sleeves before any window exists
            marginBar: 1 hours
        });
    }

    function _fundUser(address u) internal {
        t0.mint(u, 1e30);
        t1.mint(u, 1e30);
        vm.startPrank(u);
        t0.approve(HOOK, type(uint256).max);
        t1.approve(HOOK, type(uint256).max);
        vm.stopPrank();
    }

    function _boot() internal {
        if (c.getBook(0).units == 0) c.bootstrap(0, 500e18, 500e18, address(this));
    }

    // ---- sleeves

    function _open() internal returns (uint32) {
        _boot();
        return c.openSleeve(0, address(batch), 4.7e18, MIN_BOND);
    }

    function _op(int24 lo, int24 hi, int256 dL) internal pure returns (BatchStrategy.Op memory) {
        return BatchStrategy.Op(false, lo, hi, false, dL, 0, 0);
    }

    function _swapOp(bool z, int256 amt, uint160 limit) internal pure returns (BatchStrategy.Op memory) {
        return BatchStrategy.Op(true, 0, 0, z, amt, limit, type(int256).min);
    }

    function _one(BatchStrategy.Op memory a) internal pure returns (BatchStrategy.Op[] memory o) {
        o = new BatchStrategy.Op[](1);
        o[0] = a;
    }

    // the liquidity that (a0, a1) buys on a range at the pool price, with a little room for rounding
    function _liqFor(int24 lo, int24 hi, uint256 a0, uint256 a1) internal view returns (uint256) {
        (uint160 spot,,,) = manager.getSlot0(key.toId());
        uint256 l = Liq.forAmounts(spot, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), a0, a1);
        return (l * 999) / 1000;
    }

    // put the sleeve's idle on [lo, hi]
    function _deploy(uint32 id, int24 lo, int24 hi) internal returns (uint256 L) {
        Sleeve memory s = c.getSleeve(id);
        L = _liqFor(lo, hi, s.idle0, s.idle1);
        c.run(id, abi.encode(_one(_op(lo, hi, int256(L)))));
    }

    function _removeAll(uint32 id) internal {
        Sleeve memory s = c.getSleeve(id);
        if (s.ranges.length == 0) return;
        BatchStrategy.Op[] memory ops = new BatchStrategy.Op[](s.ranges.length);
        for (uint256 i; i < ops.length; ++i) ops[i] = _op(s.ranges[i].lo, s.ranges[i].hi, -int256(uint256(s.ranges[i].L)));
        c.run(id, abi.encode(ops));
    }

    // move to a new range with no swap: whatever doesnt fit stays idle
    function _move(uint32 id, int24 lo, int24 hi) internal {
        _removeAll(id);
        _deploy(id, lo, hi);
    }

    // ---- market

    function _tick() internal view returns (int24 t) {
        (, t,,) = manager.getSlot0(key.toId());
    }

    function _swap(bool zeroForOne, uint256 amountIn) internal {
        swapRouter.swap(
            key,
            IPoolManager.SwapParams(zeroForOne, -int256(amountIn), zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
    }

    function _volume(uint256 trips, uint256 size) internal {
        for (uint256 i; i < trips; ++i) {
            _swap(true, size);
            _swap(false, size);
        }
    }

    function _syncOracle() internal {
        (uint160 p,,,) = manager.getSlot0(key.toId());
        oracle.set(p);
    }

    function _poke() internal {
        vm.warp(vm.getBlockTimestamp() + 10 minutes);
        _syncOracle();
        c.poke();
    }

    function _lastExcess(uint32 id) internal returns (int256 x) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 sig = keccak256("EpochSettled(uint256,uint32,int256,uint256,uint256)");
        for (uint256 i = logs.length; i > 0; --i) {
            if (logs[i - 1].topics[0] == sig && uint256(logs[i - 1].topics[2]) == id) {
                (x,,) = abi.decode(logs[i - 1].data, (int256, uint256, uint256));
                return x;
            }
        }
        revert("no EpochSettled");
    }

    // ---- the invariant everything rests on: the hook really holds what its ledgers say it owes
    function _assertSolvent() internal view {
        uint256 owed0;
        uint256 owed1 = hook.bondTotal();
        uint8 nb = hook.bookCount();
        for (uint8 i; i < nb; ++i) {
            Book memory k = c.getBook(i);
            owed0 += k.cash0;
            owed1 += k.cash1;
        }
        uint32[] memory ids = c.liveSleeves();
        for (uint256 i; i < ids.length; ++i) {
            Sleeve memory s = c.getSleeve(ids[i]);
            owed0 += s.idle0;
            owed1 += s.idle1;
        }
        // the running totals are what adding it all up would give
        for (uint8 b; b < nb; ++b) {
            uint256 o0;
            uint256 o1;
            for (uint256 i; i < ids.length; ++i) {
                if (c.getSleeve(ids[i]).book != b) continue;
                Outside memory o = c.getOutside(ids[i]);
                o0 += o.cost0;
                o1 += o.cost1;
            }
            assertEq(c.getBook(b).out0, o0, "out0 total drifted");
            assertEq(c.getBook(b).out1, o1, "out1 total drifted");
        }
        // every vault share a sleeve or a book is owed is really there
        address[] memory vaults = c.receiptList();
        for (uint256 v; v < vaults.length; ++v) {
            uint256 sh;
            for (uint256 i; i < ids.length; ++i) {
                Outside memory o = c.getOutside(ids[i]);
                if (o.shares != 0 && o.vault == vaults[v]) sh += o.shares;
            }
            for (uint8 b; b < nb; ++b) sh += c.parked(b, vaults[v]);
            assertGe(Tok(vaults[v]).balanceOf(HOOK), sh, "vault shares short");
            assertEq(hook.owed(vaults[v]), sh, "owed total drifted");
        }
        assertGe(t0.balanceOf(HOOK), owed0, "token0 short");
        assertGe(t1.balanceOf(HOOK), owed1, "token1 short");
    }
}
