// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {CanaryHook} from "../src/CanaryHook.sol";
import {ICanaryHook} from "../src/interfaces/ICanaryHook.sol";
import {IRefOracle} from "../src/interfaces/IRefOracle.sol";

contract CanaryHookScaffoldTest is Test {
    function test_constructorStoresParameters() public {
        CanaryHook hook = new CanaryHook(IRefOracle(address(0xBEEF)), 1e16, 50e18, 5e15);
        assertEq(address(hook.oracle()), address(0xBEEF));
        assertEq(hook.W0(), 1e16);
        assertEq(hook.M_CAP(), 50e18);
        assertEq(hook.B(), 5e15);
        assertEq(uint8(hook.mode()), uint8(ICanaryHook.Mode.Normal));
    }
}
