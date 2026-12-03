// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {Day, DayReader} from "../lab/base/LabDay.sol";
import {EvidenceRun} from "./Evidence.t.sol";

// third round of PREREG.md: a market with nothing in it but jumps and the arbitrage after them.  ROUGH_BPS=100|300|500
contract RoughRun is EvidenceRun {
    uint256 constant ROUNDS = 80;

    function test_evidence() public override {} // the recorded runs are the parent's job

    function test_rough() public {
        uint256 bps = vm.envOr("ROUGH_BPS", uint256(0));
        if (bps == 0) return;
        setD = true; // same slots as run D...
        rough = true; // ...but filled: parked, parked, reserve copy, frozen range, invented edge
        fixedRun = true;
        managers = 5;
        edgePerDay = 5e14;
        for (uint256 i; i < 5; ++i) {
            wToday[i] = wStrict[i] = wReserve[i] = wPaid[i] = WAD;
            hiToday[i] = hiStrict[i] = hiReserve[i] = hiPaid[i] = WAD;
        }
        Day memory d = DayReader.load("test/lab/data/raw/day0.lab.json");
        _build(d);
        for (uint256 i; i < d.seedL.length; ++i) {
            _recorded(d.seedLo[i], d.seedHi[i], int256(d.seedL[i]), bytes32(uint256(i < d.ownSeeds ? 0 : 1)));
        }
        oracle.set(d.startPrice);
        truth = d.startPrice;
        _arbitrage();
        _start();
        uint256 start = vm.getBlockTimestamp();
        _turns();
        for (uint256 n = 1; n <= ROUNDS; ++n) {
            vm.warp(start + n * 6 hours);
            // half the jumps up and half down in the long run, the same sequence every time
            bool up = uint256(keccak256(abi.encode("rough", n))) % 2 == 0;
            int24 jump = int24(int256(bps));
            int24 t = TickMath.getTickAtSqrtPrice(truth) + (up ? jump : -jump);
            truth = TickMath.getSqrtPriceAtTick(t);
            oracle.set(truth);
            _arbitrage();
            _periodEnd();
            _turns();
        }
        _report();
        console2.log("END|rough|", bps, period, skippedPokes);
        _assertSolvent();
    }
}
