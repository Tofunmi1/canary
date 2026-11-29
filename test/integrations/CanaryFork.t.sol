// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {CanaryHook} from "../../src/CanaryHook.sol";
import {LogicBooks} from "../../src/LogicBooks.sol";
import {LogicSleeves} from "../../src/LogicSleeves.sol";
import {LogicScore} from "../../src/LogicScore.sol";
import {LogicOutside} from "../../src/LogicOutside.sol";
import {ChainlinkRefOracle, IAggregatorV3} from "../../src/oracle/ChainlinkRefOracle.sol";
import {IRefOracle} from "../../src/interfaces/IRefOracle.sol";
import {ICanary} from "../../src/interfaces/ICanary.sol";
import {BatchStrategy} from "../../src/periphery/BatchStrategy.sol";
import {V3RangeShares, INpm} from "../../src/periphery/wrappers/V3RangeShares.sol";
import {AaveLoopShares, IAavePool, ISwapRouter02} from "../../src/periphery/wrappers/AaveLoopShares.sol";
import {IUsdFeed, IV3Slot0} from "../../src/periphery/wrappers/PriceBand.sol";
import {IPair, IVault} from "../../src/interfaces/IVault.sol";
import "../../src/lib/Types.sol";

interface IAaveLiquidation {
    function liquidationCall(address collateral, address debt, address user, uint256 debtToCover, bool receiveAToken)
        external;
}

interface IErc20 {
    function approve(address, uint256) external;
    function transfer(address, uint256) external;
    function balanceOf(address) external view returns (uint256);
}

// THE WHOLE THING on a copy of mainnet: the real hook on the real PoolManager with real USDC / WETH and the real
// chainlink feed, holding REAL outside positions. needs LAB_FORK_URL, skipped without it. run with -j 1
abstract contract CanaryOnMainnet is Test {
    IPoolManager constant MANAGER = IPoolManager(0x000000000004444c5dc75cB358380D2e3dE08A90);
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant CHAINLINK = 0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419;
    address constant V3_POOL = 0x88e6A0c2dDD26FEEb64F039a2c41296FcB3f5640;
    address constant HOOK = address(0xCA0000E0); // low bits: beforeSwap + afterSwap + beforeDonate
    // aave still let USDC back loans at this block (see LabAaveFork.t.sol), so every receipt can be tried on it
    uint256 constant BLOCK = 26_089_600;

    bool on;
    ICanary c;
    CanaryHook hook;
    ChainlinkRefOracle oracle;
    uint32 id;
    address receipt;
    address bob = address(0xB0B);

    // ---- each receipt says
    function _receipt() internal virtual returns (address);
    // how much of each pool token this sleeve lends
    function _amounts(Sleeve memory s) internal pure virtual returns (uint256 max0, uint256 max1);

    function setUp() public {
        string memory url = vm.envOr("LAB_FORK_URL", string(""));
        if (bytes(url).length == 0) return;
        vm.createSelectFork(url, BLOCK);
        on = true;
        _deployCanary();
        _fundAndApprove(address(this));
        receipt = _receipt();
        c.allowReceipt(receipt, true);

        // a book of about 20,000 ETH worth, one sleeve of just under 1% of it
        (uint160 p,) = oracle.latest();
        uint256 weth = 10_000e18;
        uint256 usdc = (((weth << 96) / p) << 96) / p;
        c.bootstrap(0, (usdc * 101) / 100, (weth * 101) / 100, address(this));
        BatchStrategy batch = new BatchStrategy(c);
        id = c.openSleeve(0, address(batch), (c.bookNav(0) * 9) / 1000, 1e17);
    }

    function _deployCanary() internal {
        oracle = new ChainlinkRefOracle(IAggregatorV3(CHAINLINK), 6, 18, true);
        Config memory cfg = Config({
            w0: 1e16, mCap: 50e18, b: 5e15, stressShare: 5e14,
            sqUp: 1095445115010332226, sqDn: 894427190999915879,
            maxAge: 2 hours, tau: 2e16, freezeAfter: 1 hours,
            minBond: 1e17, leak: 1e16, bondNotice: 1 days,
            pokeGate: 0, pokeBackstop: 6 hours, pokeCooldown: 5 minutes, pokeRewardBps: 800,
            feePhi: 2e17, vestSecs: 21 days, sessionDev: 1e16,
            baseFee: 500, capFee: 10000, alpha: 5e17,
            band0: 120, band1: 600, band2: 1800
        });
        Currency c0 = Currency.wrap(USDC);
        Currency c1 = Currency.wrap(WETH);
        IRefOracle o = IRefOracle(address(oracle));
        address b = address(new LogicBooks(MANAGER, c0, c1, 0x800000, 10, o, address(this), cfg));
        address s = address(new LogicSleeves(MANAGER, c0, c1, 0x800000, 10, o, address(this), cfg));
        address r = address(new LogicScore(MANAGER, c0, c1, 0x800000, 10, o, address(this), cfg));
        address x = address(new LogicOutside(MANAGER, c0, c1, 0x800000, 10, o, address(this), cfg));
        deployCodeTo(
            "CanaryHook.sol:CanaryHook",
            abi.encode(MANAGER, c0, c1, uint24(0x800000), int24(10), o, address(this), cfg, b, s, r, x),
            HOOK
        );
        hook = CanaryHook(HOOK);
        c = ICanary(HOOK);
        (uint160 p,) = oracle.latest();
        MANAGER.initialize(PoolKey(c0, c1, 0x800000, 10, IHooks(HOOK)), p);
        hook.syncBaseFee();
    }

    function _fundAndApprove(address who) internal {
        deal(USDC, who, 200_000_000e6);
        deal(WETH, who, 100_000e18);
        vm.startPrank(who);
        IErc20(USDC).approve(HOOK, type(uint256).max);
        IErc20(WETH).approve(HOOK, type(uint256).max);
        vm.stopPrank();
    }

    modifier forked() {
        if (!on) return;
        _;
    }

    // the feed would go stale as test time passes. keep its price, refresh its timestamp
    function _later(uint256 secs) internal {
        (, bytes memory out) = CHAINLINK.staticcall(abi.encodeWithSignature("latestRoundData()"));
        (uint80 rid, int256 answer,,, uint80 a) = abi.decode(out, (uint80, int256, uint256, uint256, uint80));
        vm.warp(vm.getBlockTimestamp() + secs);
        vm.roll(vm.getBlockNumber() + secs / 12);
        vm.mockCall(
            CHAINLINK,
            abi.encodeWithSignature("latestRoundData()"),
            abi.encode(rid + 1, answer, vm.getBlockTimestamp(), vm.getBlockTimestamp(), a + 1)
        );
    }

    function _val(uint256 a0, uint256 a1) internal view returns (uint256) {
        (uint160 p,) = oracle.latest();
        return ((((a0 * p) >> 96) * p) >> 96) + a1;
    }

    function _solvent() internal view {
        Book memory k = c.getBook(0);
        uint256 owed0 = k.cash0;
        uint256 owed1 = k.cash1 + hook.bondTotal();
        uint256 shares = c.parked(0, receipt);
        uint32[] memory ids = c.liveSleeves();
        for (uint256 i; i < ids.length; ++i) {
            Sleeve memory s = c.getSleeve(ids[i]);
            owed0 += s.idle0;
            owed1 += s.idle1;
            shares += c.getOutside(ids[i]).shares;
        }
        assertGe(IErc20(USDC).balanceOf(HOOK), owed0, "USDC short");
        assertGe(IErc20(WETH).balanceOf(HOOK), owed1, "WETH short");
        assertGe(IErc20(receipt).balanceOf(HOOK), shares, "receipt shares short");
    }

    function _lend() internal returns (Outside memory o) {
        (uint256 m0, uint256 m1) = _amounts(c.getSleeve(id));
        c.lend(id, receipt, m0, m1, 1);
        o = c.getOutside(id);
        assertGt(o.shares, 0);
        assertLe(o.cost0, m0);
        assertLe(o.cost1, m1);
        _solvent();
    }

    // someone outside canary gets receipt shares for themselves
    function _getShares(address who, uint256 want) internal {
        _fundAndApprove(who);
        Outside memory o = c.getOutside(id);
        uint256 max0 = (o.cost0 * want * 3) / (o.shares * 2) + (o.cost0 == 0 ? 0 : 1000e6);
        uint256 max1 = (o.cost1 * want * 3) / (o.shares * 2) + (o.cost1 == 0 ? 0 : 1e18);
        vm.startPrank(who);
        IErc20(USDC).approve(receipt, type(uint256).max);
        IErc20(WETH).approve(receipt, type(uint256).max);
        if (c.receiptSide(receipt) == 3) {
            // a pair takes the mix it holds now, which need not be the mix we paid: offer plenty of both
            uint256 scale = 4;
            IPair(receipt).join(max0 * scale + 1000e6, max1 * scale + 1e18, who);
        } else {
            IVault(receipt).deposit(c.receiptSide(receipt) == 1 ? max0 : max1, who);
        }
        IErc20(receipt).approve(HOOK, type(uint256).max);
        vm.stopPrank();
        assertGe(IErc20(receipt).balanceOf(who), want, "setup: didnt get enough shares");
    }

    // sell a lot of WETH into the v3 pool the wrappers use, so it sits far from the feed. joining the wrapper must be
    // refused, and a canary depositor must still be able to leave with their share of everything
    function _pushedMarket() internal {
        _lend();
        address router = 0x68b3465833fb72A70ecDF485E0e4C7bD8665Fc45;
        deal(WETH, address(this), 100_000e18);
        IErc20(WETH).approve(router, type(uint256).max);
        ISwapRouter02(router).exactInputSingle(ISwapRouter02.In(WETH, USDC, 500, address(this), 12_000e18, 0, 0));
        (uint256 m0, uint256 m1) = _amounts(c.getSleeve(id));
        vm.expectRevert();
        c.lend(id, receipt, m0 / 2, m1 / 2, 1);
        uint256 shares = c.getOutside(id).shares;
        uint256 units = hook.unitsOf(0, address(this)) / 3;
        c.exit(0, units, address(this));
        assertLt(c.getOutside(id).shares, shares);
        assertGt(IErc20(receipt).balanceOf(address(this)), 0);
        _solvent();
    }

    // 1. out and straight back: close to what went, no gain recorded, nothing stuck
    function test_1_lendAndBringHome() public forked {
        Sleeve memory a = c.getSleeve(id);
        Outside memory o = _lend();
        uint256 cost = _val(o.cost0, o.cost1);
        c.redeemOutside(id, o.shares);
        Sleeve memory z = c.getSleeve(id);
        uint256 beforeV = _val(a.idle0, a.idle1);
        uint256 afterV = _val(z.idle0, z.idle1);
        assertLe(afterV, beforeV + beforeV / 100_000, "a round trip made money");
        assertGe(afterV + cost / 1000, beforeV, "a round trip cost more than 0.1% of what went out");
        console2.log("  round trip cost, hundredths of a bp of what went out:", ((beforeV > afterV ? beforeV - afterV : 0) * 1e6) / cost);
        assertEq(c.getOutside(id).shares, 0);
        assertLe(z.W, 1e18);
        _solvent();
    }

    // 2. a day later, a scoring, then home
    function test_2_aDayAndAScoring() public forked {
        Outside memory o = _lend();
        _later(7 hours);
        c.poke();
        _later(1 days);
        c.poke();
        assertLe(c.getSleeve(id).W, 1e18, "wealth rose with money outside");
        c.redeemOutside(id, o.shares);
        _solvent();
    }

    // 3. someone joins and leaves while money is out. joining brings shares, leaving hands them over, and what they
    // got is really theirs
    function test_3_joinAndLeaveWithMoneyOut() public forked {
        Outside memory o = _lend();
        uint256 units = c.getBook(0).units / 10;
        _getShares(bob, o.shares / 9);
        vm.prank(bob);
        c.deposit(0, units, type(uint128).max, type(uint128).max, bob);
        _solvent();
        assertGe(c.getOutside(id).shares * 10, o.shares * 11 - 10, "existing holders lost share backing");

        uint256 had = IErc20(receipt).balanceOf(bob);
        Outside memory mid = c.getOutside(id);
        uint256 total = c.getBook(0).units;
        vm.prank(bob);
        c.exit(0, units, bob);
        assertEq(IErc20(receipt).balanceOf(bob) - had, (mid.shares * units) / total);
        _solvent();

        // bob redeems on their own
        uint256 all = IErc20(receipt).balanceOf(bob);
        uint256 w0 = IErc20(USDC).balanceOf(bob);
        uint256 w1 = IErc20(WETH).balanceOf(bob);
        vm.prank(bob);
        IVault(receipt).redeem(all, bob, bob);
        assertEq(IErc20(receipt).balanceOf(bob), 0);
        assertTrue(IErc20(USDC).balanceOf(bob) > w0 || IErc20(WETH).balanceOf(bob) > w1, "bob got nothing");
        c.redeemOutside(id, c.getOutside(id).shares);
        _solvent();
    }

    // 4. close with money out, then anyone brings the parked shares home
    function test_4_closeThenBringParkedHome() public forked {
        Outside memory o = _lend();
        c.close(id);
        assertEq(c.parked(0, receipt), o.shares);
        _solvent();
        uint256 cash = _val(c.getBook(0).cash0, c.getBook(0).cash1);
        vm.prank(address(0x5A11));
        c.redeemParked(0, receipt, o.shares);
        assertGt(_val(c.getBook(0).cash0, c.getBook(0).cash1), cash + (_val(o.cost0, o.cost1) * 99) / 100);
        _solvent();
    }

    // does this receipt have to say what its exposure is? (a borrow does)
    function _reports() internal pure virtual returns (bool) {
        return false;
    }

    // 6. SCORED on the real thing: marked by actually redeeming and rolling it back, twice a day apart
    function test_6_markedByARealTrialRedemption() public forked {
        c.setScoring(receipt, true, _reports(), 500);
        uint256 sharesBefore = IErc20(receipt).balanceOf(HOOK);
        Outside memory o = _lend();
        uint256 cost = _val(o.cost0, o.cost1);
        assertApproxEqRel(o.mark, cost, 0.005e18, "mark far from what went in");
        assertEq(IErc20(receipt).balanceOf(HOOK) - sharesBefore, o.shares, "the trial left a trace");
        if (_reports()) assertTrue(o.exp0 != 0);
        _later(7 hours);
        uint256 g = gasleft();
        c.poke();
        console2.log("  poke gas with one real position to try:", g - gasleft());
        _later(1 days);
        c.poke();
        Outside memory z = c.getOutside(id);
        assertEq(z.markedAt, vm.getBlockTimestamp(), "trial didnt work at the last poke");
        assertApproxEqRel(z.mark, cost, 0.01e18);
        _solvent();
        c.redeemOutside(id, z.shares);
        assertEq(c.getOutside(id).mark, 0);
        _solvent();
    }

    // 5. and the last depositor out takes everything, shares included
    function test_5_everyoneLeaves() public forked {
        _lend();
        uint256 units = hook.unitsOf(0, address(this));
        c.exit(0, units, address(this));
        assertEq(c.getOutside(id).shares, 0, "shares left behind");
        assertGt(IErc20(receipt).balanceOf(address(this)), 0);
    }
}

// ---------------------------------------------------------------- real vaults, nothing of ours in between

abstract contract UsdcVaultOnCanary is CanaryOnMainnet {
    function _amounts(Sleeve memory s) internal pure override returns (uint256, uint256) {
        return (s.idle0 / 2, 0);
    }
}

contract SteakhouseUsdcOnCanary is UsdcVaultOnCanary {
    function _receipt() internal pure override returns (address) {
        return 0xBEEF01735c132Ada46AA9aA4c54623cAA92A64CB;
    }
}

contract GauntletUsdcPrimeOnCanary is UsdcVaultOnCanary {
    function _receipt() internal pure override returns (address) {
        return 0xdd0f28e19C1780eb6396170735D45153D261490d;
    }
}

contract SteakhouseEthOnCanary is CanaryOnMainnet {
    function _receipt() internal pure override returns (address) {
        return 0xBEEf050ecd6a16c4e7bfFbB52Ebba7846C4b8cD4;
    }

    function _amounts(Sleeve memory s) internal pure override returns (uint256, uint256) {
        return (0, s.idle1 / 2);
    }
}

// ---------------------------------------------------------------- other protocols. nothing written for any of them

abstract contract WethVaultOnCanary is CanaryOnMainnet {
    function _amounts(Sleeve memory s) internal pure override returns (uint256, uint256) {
        return (0, s.idle1 / 2);
    }
}

// aave's own 4626 wrapper over its deposits
contract AaveUsdcVaultOnCanary is UsdcVaultOnCanary {
    function _receipt() internal pure override returns (address) {
        return 0xD4fa2D31b7968E448877f69A96DE69f5de8cD23E;
    }
}

contract AaveWethVaultOnCanary is WethVaultOnCanary {
    function _receipt() internal pure override returns (address) {
        return 0x0bfc9d54Fc184518A81162F8fB99c2eACa081202;
    }
}

contract FluidUsdcOnCanary is UsdcVaultOnCanary {
    function _receipt() internal pure override returns (address) {
        return 0x9Fb7b4477576Fe5B32be4C1843aFB1e55F251B33;
    }
}

contract FluidWethOnCanary is WethVaultOnCanary {
    function _receipt() internal pure override returns (address) {
        return 0x90551c1795392094FE6D29B758EcCD233cFAa260;
    }
}

contract EulerUsdcOnCanary is UsdcVaultOnCanary {
    function _receipt() internal pure override returns (address) {
        return 0x797DD80692c3b2dAdabCe8e30C07fDE5307D48a9;
    }
}

contract EulerWethOnCanary is WethVaultOnCanary {
    function _receipt() internal pure override returns (address) {
        return 0xD8b27CF359b7D15710a5BE299AF6e7Bf904984C2;
    }
}

// ---------------------------------------------------------------- another pool, through our wrapper

contract V3RangeOnCanary is CanaryOnMainnet {
    function _receipt() internal override returns (address) {
        (, int24 tick,,,,,) = IV3Slot0(V3_POOL).slot0();
        int24 mid = (tick / 10) * 10;
        return address(
            new V3RangeShares(
                INpm(0xC36442b4a4522E871399CD717aBDD847Ab11FE88), USDC, WETH, IUsdFeed(CHAINLINK), IV3Slot0(V3_POOL), mid - 500, mid + 500
            )
        );
    }

    function _amounts(Sleeve memory s) internal pure override returns (uint256, uint256) {
        return (s.idle0 / 2, s.idle1 / 2);
    }

    function test_aPushedMarket_refusesTheWrapper_butNeverTheExit() public forked {
        _pushedMarket();
    }
}

// ---------------------------------------------------------------- borrowing, through ONE wrapper, both ways round

abstract contract AaveLoopOnCanary is CanaryOnMainnet {
    function _short() internal pure virtual returns (bool);

    function _reports() internal pure override returns (bool) {
        return true;
    }

    function _receipt() internal override returns (address) {
        return address(
            new AaveLoopShares(
                IAavePool(0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2),
                ISwapRouter02(0x68b3465833fb72A70ecDF485E0e4C7bD8665Fc45),
                MANAGER,
                USDC,
                WETH,
                IUsdFeed(CHAINLINK),
                IV3Slot0(V3_POOL),
                _short(),
                3000
            )
        );
    }

    function _amounts(Sleeve memory s) internal pure override returns (uint256, uint256) {
        return _short() ? (s.idle0 / 2, uint256(0)) : (uint256(0), s.idle1 / 2);
    }

    // the position points the way the name says: what it owns and owes, token by token (no price is moved here)
    function test_itPointsTheRightWay() public forked {
        _lend();
        AaveLoopShares w = AaveLoopShares(receipt);
        (, bytes memory out) = CHAINLINK.staticcall(abi.encodeWithSignature("latestRoundData()"));
        (, int256 usd8,,,) = abi.decode(out, (uint80, int256, uint256, uint256, uint80));
        uint256 own = w.collateral() + IErc20(w.asset_()).balanceOf(receipt);
        // net WETH held: positive = long, negative = short
        int256 eth = _short() ? -int256(w.debt()) : int256(own);
        int256 net = _short() ? int256(own) - int256((w.debt() * uint256(usd8)) / 1e20) : int256(own) - int256((w.debt() * 1e20) / uint256(usd8));
        assertGt(net, 0, "owes more than it owns");
        if (_short()) {
            assertLt(eth, 0);
        } else {
            // more ETH than the money put in would buy: that is the leverage
            assertGt(eth * 100, net * 120);
        }
    }

    function test_aPushedMarket_refusesTheWrapper_butNeverTheExit() public forked {
        _pushedMarket();
    }

    // aave paused or not, pushed or not: leaving canary only moves shares
    function test_aaveRefusingToCooperateDoesntTrapAnyone() public forked {
        _lend();
        vm.mockCallRevert(0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2, abi.encodeWithSelector(IAavePool.repay.selector), "paused");
        uint256 shares = c.getOutside(id).shares;
        vm.expectRevert();
        c.redeemOutside(id, shares);
        c.exit(0, hook.unitsOf(0, address(this)) / 2, address(this));
        assertGt(IErc20(receipt).balanceOf(address(this)), 0);
        _solvent();
    }

    // LIQUIDATION, for real: aave's price is moved until a liquidator can seize collateral, then one does. only aave's
    // oracle is moved, the market and chainlink stay, so what a share is worth afterwards shows what was lost
    function test_liquidation_sharesLoseButNothingElseBreaks() public forked {
        c.setScoring(receipt, true, true, 500);
        _lend();
        _later(7 hours);
        c.poke();
        AaveLoopShares w = AaveLoopShares(receipt);
        uint256 markBefore = c.getOutside(id).mark;
        uint256 wBefore = c.getSleeve(id).W;
        (uint256 coll0, uint256 debt0_) = (w.collateral(), w.debt());

        address aaveOracle = 0x54586bE62E3c3580375aE3723C145253060Ca0C2;
        (, bytes memory out) = aaveOracle.staticcall(abi.encodeWithSignature("getAssetPrice(address)", WETH));
        uint256 price = abi.decode(out, (uint256));
        // a short breaks when eth soars, a long when it collapses
        uint256 crazy = _short() ? price * 3 : price / 4;
        vm.mockCall(aaveOracle, abi.encodeWithSignature("getAssetPrice(address)", WETH), abi.encode(crazy));

        address debtToken = _short() ? WETH : USDC;
        address collToken = _short() ? USDC : WETH;
        address liquidator = address(0x11C);
        deal(debtToken, liquidator, _short() ? 10_000e18 : 100_000_000e6);
        vm.startPrank(liquidator);
        IErc20(debtToken).approve(0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2, type(uint256).max);
        IAaveLiquidation(0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2).liquidationCall(
            collToken, debtToken, receipt, type(uint256).max, false
        );
        vm.stopPrank();
        vm.clearMockedCalls();
        _later(1 hours); // refreshes our chainlink mock, which clearing removed

        assertLt(w.collateral(), coll0, "nothing was seized");
        assertLt(w.debt(), debt0_, "nothing was repaid");
        console2.log("  collateral seized, bps:", ((coll0 - w.collateral()) * 10_000) / coll0);

        // canary scores the loss, and still works: exit in shares, then bring the rest home
        _later(7 hours);
        c.poke();
        uint256 markAfter = c.getOutside(id).mark;
        assertLt(markAfter, markBefore, "the loss didnt show in the mark");
        assertLt(c.getSleeve(id).W, wBefore, "or in the score");
        console2.log("  mark lost, bps:", ((markBefore - markAfter) * 10_000) / markBefore);
        c.exit(0, hook.unitsOf(0, address(this)) / 4, address(this));
        _solvent();
        c.redeemOutside(id, c.getOutside(id).shares);
        assertEq(c.getOutside(id).shares, 0);
        _solvent();
    }

    // the debt is real
    function test_itReallyOwes() public forked {
        _lend();
        assertGt(AaveLoopShares(receipt).debt(), 0);
        assertGt(AaveLoopShares(receipt).collateral(), 0);
    }
}

contract AaveShortOnCanary is AaveLoopOnCanary {
    function _short() internal pure override returns (bool) {
        return true;
    }
}

contract AaveLongOnCanary is AaveLoopOnCanary {
    function _short() internal pure override returns (bool) {
        return false;
    }
}
