// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

// Exists only so Foundry compiles v4-core's PoolManager (pinned to exactly 0.8.26) as its own unit.
// Tests deploy it with vm.deployCode("PoolManager.sol:PoolManager", ...) so they can stay on our ^0.8.38 pragma.
import {PoolManager} from "v4-core/PoolManager.sol";
