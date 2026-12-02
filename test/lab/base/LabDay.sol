// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Vm} from "forge-std/Vm.sol";

// one recorded day, as data/prepare.py writes it (<day>.lab.json: token0 = WETH, token1 = USDC)
struct Day {
    uint160 startPrice;
    uint256 first;
    uint256 last;
    uint256 timestamp;
    uint256 ownSeeds;
    uint256 protocolDiv; // the protocol took 1/this of every fee. 0 = nothing
    int256[] seedLo;
    int256[] seedHi;
    uint256[] seedL;
    uint256[] kind; // 0 swap, 1 add/remove, 2 flash fee
    uint256[] blockNo;
    int256[] lo;
    int256[] hi;
    int256[] dL;
    uint256[] zeroForOne;
    uint256[] amountIn;
    uint256[] price;
    uint256[] paid0;
    uint256[] paid1;
    uint256[] oracleBlock;
    uint256[] oraclePrice;
    uint256[] baseFeeWei;
    uint256[] aave0; // borrow apr bps, supply apr bps, ltv, liquidation threshold, bonus
    uint256[] aave1;
}

library DayReader {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function load(string memory path) internal view returns (Day memory d) {
        string memory j = vm.readFile(path);
        d.startPrice = uint160(vm.parseJsonUint(j, ".startPrice"));
        d.first = vm.parseJsonUint(j, ".firstBlock");
        d.last = vm.parseJsonUint(j, ".lastBlock");
        d.timestamp = vm.parseJsonUint(j, ".timestamp");
        d.ownSeeds = vm.parseJsonUint(j, ".seed_own");
        d.protocolDiv = vm.parseJsonUint(j, ".protocolDiv");
        d.seedLo = vm.parseJsonIntArray(j, ".seed_lo");
        d.seedHi = vm.parseJsonIntArray(j, ".seed_hi");
        d.seedL = vm.parseJsonUintArray(j, ".seed_L");
        d.kind = vm.parseJsonUintArray(j, ".kind");
        d.blockNo = vm.parseJsonUintArray(j, ".block");
        d.lo = vm.parseJsonIntArray(j, ".lo");
        d.hi = vm.parseJsonIntArray(j, ".hi");
        d.dL = vm.parseJsonIntArray(j, ".dL");
        d.zeroForOne = vm.parseJsonUintArray(j, ".zeroForOne");
        d.amountIn = vm.parseJsonUintArray(j, ".amountIn");
        d.price = vm.parseJsonUintArray(j, ".price");
        d.paid0 = vm.parseJsonUintArray(j, ".paid0");
        d.paid1 = vm.parseJsonUintArray(j, ".paid1");
        d.oracleBlock = vm.parseJsonUintArray(j, ".oracleBlock");
        d.oraclePrice = vm.parseJsonUintArray(j, ".oraclePrice");
        d.baseFeeWei = vm.parseJsonUintArray(j, ".baseFeeWei");
        d.aave0 = vm.parseJsonUintArray(j, ".aave0");
        d.aave1 = vm.parseJsonUintArray(j, ".aave1");
    }
}
