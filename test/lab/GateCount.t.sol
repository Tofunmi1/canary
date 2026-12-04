// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {LabWorld} from "./LabWorld.sol";
import {LabStrategy} from "./base/LabStrategy.sol";
import {Day} from "./base/LabDay.sol";
import {FeeGated, FeeGatedWide} from "./strategies/FeeGated.sol";

// how much of a day the fee gate actually spends in the pool. not a verdict, just the count the report needs
contract GateCount is LabWorld {
    function test_count() public {
        // the raw days are big and fetched with test/lab/data/fetch.py, they are not in the repo
        if (!vm.exists(string.concat(vm.projectRoot(), "/test/lab/data/raw/day19.lab.json"))) {
            console2.log("raw days not fetched, skipping");
            return;
        }
        _count("raw/day19", address(new FeeGated()));
        _count("raw/day7", address(new FeeGated()));
        _count("raw/day19", address(new FeeGatedWide()));
        _count("raw/day7", address(new FeeGatedWide()));
    }

    function _count(string memory which, address who) internal {
        Day memory d = _loadDay(which);
        _build(d);
        _plug(LabStrategy(who), 100_000);
        _play(d, 0);
        (uint256 i, uint256 o) = _bars(who);
        console2.log(which, i, o);
    }

    function _bars(address who) internal view returns (uint256, uint256) {
        return (FeeGated(who).barsIn(), FeeGated(who).barsOut());
    }
}
