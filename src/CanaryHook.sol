// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {ICanaryHook} from "./interfaces/ICanaryHook.sol";
import {IRefOracle} from "./interfaces/IRefOracle.sol";

/// @title CanaryHook (scaffold)
/// @notice Skeleton only. Each TODO names the item in docs/SPEC.md that decides it. Nothing here is audited or complete.
/// The v4 hook permissions and the PoolManager wiring are added with the first hook test, after the Wealth library is done.
contract CanaryHook is ICanaryHook {
    IRefOracle public immutable oracle;
    uint256 public immutable W0;       // starting weight, 1e16 = 1%
    uint256 public immutable M_CAP;    // wealth cap, 50e18
    uint256 public immutable B;        // clip and stop level, 5e15 = 0.5%

    Mode public mode;                  // spec item 5

    constructor(IRefOracle oracle_, uint256 w0, uint256 mCap, uint256 b) {
        oracle = oracle_; W0 = w0; M_CAP = mCap; B = b;
    }

    // TODO spec item 6: poke() with fee-budget gate and reward paid from sleeve fees; no inline checkpoint on swaps.
    function poke() external pure {
        revert("TODO");
    }

    // TODO spec item 1: incumbent stress cap, passive reserve sleeve, permissionless deleverage.
    function deleverageIncumbent() external pure {
        revert("TODO");
    }

    // TODO: in-kind exit (always available, no oracle).
    function exit(uint256, address) external pure {
        revert("TODO");
    }
}
