// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

// types the libraries need
interface ICanaryTypes {
    enum Mode { Normal, Degraded, Frozen } // spec item 5

    event EpochSettled(uint256 indexed epoch, uint32 indexed sleeve, int256 excessWad, uint256 wealthWad, uint256 executedFractionWad);
    event ModeChanged(Mode indexed mode);
}
