// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {PoolModifyLiquidityTest} from "v4-core/test/PoolModifyLiquidityTest.sol";

import {CanaryHook} from "../src/CanaryHook.sol";
import {LogicBooks} from "../src/LogicBooks.sol";
import {LogicSleeves} from "../src/LogicSleeves.sol";
import {LogicScore} from "../src/LogicScore.sol";
import {LogicOutside} from "../src/LogicOutside.sol";
import {AdaptiveMarketMaker} from "../src/periphery/AdaptiveMarketMaker.sol";
import {GenericStrategy} from "../src/periphery/GenericStrategy.sol";
import {BatchStrategy} from "../src/periphery/BatchStrategy.sol";
import {StableBand} from "../src/periphery/StableBand.sol";
import {ICanary} from "../src/interfaces/ICanary.sol";
import {Config} from "../src/lib/Types.sol";
import {HookMiner} from "./lib/HookMiner.sol";
import {Presets} from "./lib/Presets.sol";
import {StrategyPresets} from "./lib/StrategyPresets.sol";
import {LocalToken, LocalFeed, LocalMarket} from "./local/LocalParts.sol";
import {LocalRouter, LocalPositions} from "./local/LocalTrade.sol";

// everything the website needs, on a fresh anvil. run it with app/local.sh
// accounts are anvil's unlocked ones: 0 deploys and is admin, 1 owns the fund, 2 manages strategies, 3 is somebody new
contract Local is Script {
    address constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    uint160 constant FLAGS = 0xE0;
    int24 constant SPACING = 10;
    uint160 constant PRICE_2000 = 3543191142285914205922034323214; // sqrt(2000) in Q96
    uint256 constant MIN_BOND = 100e18;

    IPoolManager manager;
    LocalToken t0;
    LocalToken t1;
    LocalFeed feed;
    PoolSwapTest swapRouter;
    CanaryHook hook;
    PoolKey key;
    Config cfg;

    function run() external {
        require(block.chainid == 31337, "local chain only");
        address admin = vm.envAddress("ADMIN");
        address depositor = vm.envAddress("DEPOSITOR");
        address curator = vm.envAddress("CURATOR");
        address newcomer = vm.envAddress("NEWCOMER");

        vm.startBroadcast(admin);
        _pool(admin);
        _hook(admin);
        LocalMarket market = _market(depositor, curator);
        // somebody with tokens and nothing in the fund yet
        t0.mint(newcomer, 20e18);
        t1.mint(newcomer, 50_000e18);
        AdaptiveMarketMaker adaptive = new AdaptiveMarketMaker(ICanary(address(hook)), manager, feed, _id(), SPACING);
        GenericStrategy generic = new GenericStrategy(ICanary(address(hook)), manager, feed, _id(), SPACING);
        // the only strategy with a positive result anywhere in our work: one static band, held (docs/STABLE_BAND.md)
        StableBand band = new StableBand(ICanary(address(hook)), manager, feed, _id(), SPACING);
        string memory trade = string.concat(
            '","router":"', vm.toString(address(new LocalRouter(manager, key))),
            '","positions":"', vm.toString(address(new LocalPositions(manager, key))),
            // the manual one: its manager picks every trade. the site uses it to play a manager who only loses
            '","batch":"', vm.toString(address(new BatchStrategy(ICanary(address(hook)))))
        );
        vm.stopBroadcast();

        // the fund: 250 tETH + 500,000 tUSDC, about a million
        vm.startBroadcast(depositor);
        t0.approve(address(hook), type(uint256).max);
        t1.approve(address(hook), type(uint256).max);
        ICanary(address(hook)).bootstrap(0, 250e18, 500_000e18, depositor);
        vm.stopBroadcast();

        string memory who = string.concat(
            trade, '","depositor":"', vm.toString(depositor), '","curator":"', vm.toString(curator),
            '","newcomer":"', vm.toString(newcomer)
        );
        _write(address(market), address(adaptive), address(generic), address(band), who, abi.encode(adaptive.defaults()), abi.encode(band.defaults()));
    }

    function _id() internal view returns (PoolId) {
        return PoolIdLibrary.toId(key);
    }

    function _pool(address admin) internal {
        bytes memory code = abi.encodePacked(vm.getCode("out/PoolManager.sol/PoolManager.json"), abi.encode(admin));
        address m;
        assembly {
            m := create(0, add(code, 32), mload(code))
        }
        require(m != address(0), "pool manager");
        manager = IPoolManager(m);
        LocalToken a = new LocalToken();
        LocalToken b = new LocalToken();
        (t0, t1) = address(a) < address(b) ? (a, b) : (b, a);
        t0.name_("tETH");
        t1.name_("tUSDC");
        feed = new LocalFeed();
        feed.set(PRICE_2000);
        swapRouter = new PoolSwapTest(manager);
    }

    function _hook(address admin) internal {
        cfg = Presets.build(Presets.PoolClass.Volatile30, MIN_BOND, 0);
        // the local market only runs for two hours, so its bars are five minutes: the local equivalent of the lab's
        // fifteen. the gate is left ON, which is the point of it: this pair is volatile and the hook has to say so.
        cfg.marginBar = 5 minutes;
        uint24 fee = LPFeeLibrary.DYNAMIC_FEE_FLAG;
        Currency c0 = Currency.wrap(address(t0));
        Currency c1 = Currency.wrap(address(t1));
        uint256 nonce = vm.getNonce(admin);
        address[4] memory mods;
        for (uint256 i; i < 4; ++i) mods[i] = vm.computeCreateAddress(admin, nonce + i);
        bytes memory args = abi.encode(manager, c0, c1, fee, SPACING, feed, admin, cfg, mods[0], mods[1], mods[2], mods[3]);
        (address predicted, bytes32 salt) = HookMiner.find(CREATE2_DEPLOYER, FLAGS, type(CanaryHook).creationCode, args);
        require(address(new LogicBooks(manager, c0, c1, fee, SPACING, feed, admin, cfg)) == mods[0], "nonce");
        require(address(new LogicSleeves(manager, c0, c1, fee, SPACING, feed, admin, cfg)) == mods[1], "nonce");
        require(address(new LogicScore(manager, c0, c1, fee, SPACING, feed, admin, cfg)) == mods[2], "nonce");
        require(address(new LogicOutside(manager, c0, c1, fee, SPACING, feed, admin, cfg)) == mods[3], "nonce");
        hook = new CanaryHook{salt: salt}(
            manager, c0, c1, fee, SPACING, feed, admin, cfg, mods[0], mods[1], mods[2], mods[3]
        );
        require(address(hook) == predicted, "hook address");
        key = PoolKey(c0, c1, fee, SPACING, IHooks(address(hook)));
        manager.initialize(key, PRICE_2000);
        hook.syncBaseFee();
    }

    // other people's liquidity (about 20m full range) so the fund is a small part of the pool, and the fake traders
    function _market(address depositor, address curator) internal returns (LocalMarket market) {
        address admin = hook.admin();
        PoolModifyLiquidityTest lp = new PoolModifyLiquidityTest(manager);
        t0.mint(admin, 100_000e18);
        t1.mint(admin, 200_000_000e18);
        t0.approve(address(lp), type(uint256).max);
        t1.approve(address(lp), type(uint256).max);
        lp.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(-887270, 887270, 223_607e18, 0), "");
        market = new LocalMarket(manager, swapRouter, feed, key);
        t0.mint(address(market), 1e30);
        t1.mint(address(market), 1e33);
        t0.mint(depositor, 1_000e18);
        t1.mint(depositor, 2_000_000e18);
        t1.mint(curator, 10_000e18);
    }

    // one json for the site. split into small pieces because a single concat of all of it runs the stack out
    function _write(
        address market, address adaptive, address generic, address band, string memory who,
        bytes memory defaults, bytes memory bandCfg
    ) internal {
        string memory presets = _presets();
        string memory head = string.concat(
            '{"chainId":31337,"manager":"', vm.toString(address(manager)), '","hook":"', vm.toString(address(hook)),
            '","token0":"', vm.toString(address(t0)), '","token1":"', vm.toString(address(t1)),
            '","feed":"', vm.toString(address(feed)), '","market":"', vm.toString(market),
            '","adaptive":"', vm.toString(adaptive), '","generic":"', vm.toString(generic),
            '","band":"', vm.toString(band)
        );
        vm.writeFile("app/public/data/local.json", string.concat(head, _body(who), _tail(presets, defaults, bandCfg)));
    }

    function _presets() internal returns (string memory presets) {
        for (uint256 i; i < StrategyPresets.COUNT; ++i) {
            presets = string.concat(
                presets, i == 0 ? "" : ",", '"',
                vm.toString(abi.encode(StrategyPresets.build(StrategyPresets.Family(i)))), '"'
            );
        }
    }

    function _body(string memory who) internal view returns (string memory) {
        string memory b1 = string.concat(
            who, '","w0":"', vm.toString(cfg.w0), '","clip":"', vm.toString(cfg.b), '","minBond":"',
            vm.toString(cfg.minBond), '","feePhi":"', vm.toString(cfg.feePhi), '","vestSecs":',
            vm.toString(cfg.vestSecs), ',"bondNotice":', vm.toString(cfg.bondNotice)
        );
        string memory b2 = string.concat(
            ',"cooldown":', vm.toString(cfg.pokeCooldown), ',"backstop":', vm.toString(cfg.pokeBackstop),
            ',"spacing":10,"runLossPerDay":"', vm.toString(cfg.runLossPerDay), '","marginMaxS2":"',
            vm.toString(cfg.marginMaxS2), '","marginBar":', vm.toString(cfg.marginBar)
        );
        return string.concat(b1, b2);
    }

    function _tail(string memory presets, bytes memory defaults, bytes memory bandCfg)
        internal
        returns (string memory)
    {
        string memory t1 = string.concat(',"presets":[', presets, '],"adaptiveDefaults":"', vm.toString(defaults));
        return string.concat(t1, '","bandDefaults":"', vm.toString(bandCfg), '"}');
    }
}
