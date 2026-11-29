// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";

import {CanaryHook} from "../src/CanaryHook.sol";
import {LogicBooks} from "../src/LogicBooks.sol";
import {LogicSleeves} from "../src/LogicSleeves.sol";
import {LogicScore} from "../src/LogicScore.sol";
import {LogicOutside} from "../src/LogicOutside.sol";
import {BatchStrategy} from "../src/periphery/BatchStrategy.sol";
import {ICanary} from "../src/interfaces/ICanary.sol";
import {IRefOracle} from "../src/interfaces/IRefOracle.sol";
import {Config} from "../src/lib/Types.sol";
import {HookMiner} from "./lib/HookMiner.sol";
import {Presets} from "./lib/Presets.sol";

// forge script script/Deploy.s.sol                       -> mines and prints, deploys nothing
// DEPLOY=1 forge script script/Deploy.s.sol --broadcast   -> three modules, then the hook, then the batch strategy
// env: MANAGER TOKEN0 TOKEN1 ORACLE ADMIN MIN_BOND, optional POOL_CLASS (0,1,2) POKE_GATE TICK_SPACING INIT_SQRT
contract Deploy is Script {
    address constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    uint160 constant FLAGS = 0xE0; // beforeSwap + afterSwap + beforeDonate

    struct P {
        IPoolManager manager;
        Currency c0;
        Currency c1;
        int24 spacing;
        IRefOracle oracle;
        address admin;
        address sender;
    }

    function run() external {
        P memory p;
        p.manager = IPoolManager(vm.envAddress("MANAGER"));
        p.c0 = Currency.wrap(vm.envAddress("TOKEN0"));
        p.c1 = Currency.wrap(vm.envAddress("TOKEN1"));
        require(Currency.unwrap(p.c0) < Currency.unwrap(p.c1), "token0 must be the lower address");
        p.spacing = int24(int256(vm.envOr("TICK_SPACING", uint256(60))));
        p.oracle = IRefOracle(vm.envAddress("ORACLE"));
        p.admin = vm.envAddress("ADMIN");
        p.sender = vm.envOr("SENDER", msg.sender);
        Config memory cfg = Presets.build(
            Presets.PoolClass(vm.envOr("POOL_CLASS", uint256(0))), vm.envUint("MIN_BOND"), vm.envOr("POKE_GATE", uint256(0))
        );
        _deploy(p, cfg);
    }

    function _deploy(P memory p, Config memory cfg) internal {
        uint24 fee = LPFeeLibrary.DYNAMIC_FEE_FLAG;
        uint256 nonce = vm.getNonce(p.sender);
        address[4] memory mods;
        for (uint256 i; i < 4; ++i) mods[i] = vm.computeCreateAddress(p.sender, nonce + i);
        bytes memory args =
            abi.encode(p.manager, p.c0, p.c1, fee, p.spacing, p.oracle, p.admin, cfg, mods[0], mods[1], mods[2], mods[3]);
        (address predicted, bytes32 salt) = HookMiner.find(CREATE2_DEPLOYER, FLAGS, type(CanaryHook).creationCode, args);
        console2.log("hook address", predicted);
        console2.logBytes32(salt);
        if (vm.envOr("DEPLOY", uint256(0)) != 1) return;

        vm.startBroadcast(p.sender);
        require(address(new LogicBooks(p.manager, p.c0, p.c1, fee, p.spacing, p.oracle, p.admin, cfg)) == mods[0], "nonce");
        require(address(new LogicSleeves(p.manager, p.c0, p.c1, fee, p.spacing, p.oracle, p.admin, cfg)) == mods[1], "nonce");
        require(address(new LogicScore(p.manager, p.c0, p.c1, fee, p.spacing, p.oracle, p.admin, cfg)) == mods[2], "nonce");
        require(address(new LogicOutside(p.manager, p.c0, p.c1, fee, p.spacing, p.oracle, p.admin, cfg)) == mods[3], "nonce");
        CanaryHook h = new CanaryHook{salt: salt}(
            p.manager, p.c0, p.c1, fee, p.spacing, p.oracle, p.admin, cfg, mods[0], mods[1], mods[2], mods[3]
        );
        require(address(h) == predicted, "hook address");
        new BatchStrategy(ICanary(address(h)));
        uint160 init = uint160(vm.envOr("INIT_SQRT", uint256(0)));
        if (init != 0) {
            p.manager.initialize(PoolKey(p.c0, p.c1, fee, p.spacing, IHooks(address(h))), init);
            h.syncBaseFee();
        }
        vm.stopBroadcast();
        console2.log("deployed", address(h));
    }
}
