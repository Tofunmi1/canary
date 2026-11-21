// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

/// @notice Public surface of the Canary hook that is already decided in docs/SPEC.md. Everything else is added as it is built.
interface ICanaryHook {
    enum Mode { Normal, Degraded, Frozen }   // spec item 5

    event EpochSettled(uint256 indexed epoch, uint8 indexed sleeve, int256 excessWad, uint256 wealthWad, uint256 executedFractionWad);
    event Promoted(uint8 indexed newIncumbent, uint8 indexed oldIncumbent);
    event ModeChanged(Mode indexed mode);

    /// @notice Permissionless checkpoint: re-mark every sleeve at the reference price (spec item 6). Swaps never checkpoint.
    function poke() external;

    /// @notice Permissionless: move the incumbent toward full range when a stop, a degraded oracle or the stress cap requires it (spec item 1).
    function deleverageIncumbent() external;

    /// @notice In-kind exit; always available, needs no oracle.
    function exit(uint256 shares, address to) external;
}
