// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {LabWorld} from "./LabWorld.sol";
import {LabStrategy} from "./base/LabStrategy.sol";
import {Day} from "./base/LabDay.sol";

// one job = one strategy on one recorded day. use ./lab.py, not this directly
contract LabRun is LabWorld {
    function test_job() public {
        string memory who = vm.envOr("LAB_STRATEGY", string(""));
        if (bytes(who).length == 0) return; // not a lab run
        Day memory d = _loadDay(vm.envString("LAB_DAY"));
        _build(d);
        _plug(LabStrategy(deployCode(who)), vm.envOr("LAB_CAPITAL_USD", uint256(100_000)));
        _print(_play(d, 0));
        _probe("nBars");
        _probe("nOk");
        _probe("nIn");
        _probe("lastS2");
        _probe("maxS2");
        _probe("minS2");
        _probe("lastW");
    }

    // a strategy may expose extra counters for the report; print them when it does
    function _probe(string memory k) internal view {
        (bool ok, bytes memory d) =
            address(strat).staticcall(abi.encodeWithSelector(bytes4(keccak256(bytes(string.concat(k, "()"))))));
        if (ok && d.length == 32) {
            console2.log(string.concat("R ", k, "=", vm.toString(abi.decode(d, (uint256)))));
        }
    }

    function _kv(string memory k, uint256 v) internal pure {
        console2.log(string.concat("R ", k, "=", vm.toString(v)));
    }

    function _print(Result memory r) internal pure {
        _kv("start", r.start);
        _kv("end", r.end);
        _kv("hold", r.hold);
        _kv("gasCost", r.gasCost);
        _kv("fees", r.fees);
        _kv("worstFall", r.worstFall);
        console2.log(string.concat("R exposure=", vm.toString(r.exposure)));
        _kv("txs", r.txs);
        _kv("attacked", r.attacked);
        _kv("attackerGot", r.attackerGot);
        _kv("lpOps", r.lpOps);
        _kv("swaps", r.swaps);
        _kv("fills", r.fills);
        _kv("barGasMax", r.barGasMax);
        _kv("trades", r.trades);
        _kv("turnedAway", r.turnedAway);
        _kv("gasLost", r.gasLost);
        _kv("pickedOff", r.pickedOff);
        _kv("drift", r.drift);
        _kv("errors", r.errors);
        _kv("hookErrors", r.hookErrors);
        _kv("liquidations", r.liquidations);
        _kv("unwindFailed", r.unwindFailed);
        _kv("standIns", r.standIns);
        console2.log(string.concat("R firstError=", vm.toString(r.firstError)));
    }
}
