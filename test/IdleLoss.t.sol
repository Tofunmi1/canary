// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import "../src/lib/Types.sol";
import {LongLimitBase} from "./LongLimit.t.sol";

// was a hole: wealth moved by c * x, and c is the part of the allowance in positions when the epoch OPENED, so an
// epoch opened empty could lose for free. a bad score now counts by the most that was in the pool
contract IdleLossTest is LongLimitBase {
    function test_positionsAddedAfterTheOpenCannotLoseForFree() public {
        uint32 id = _open();
        _deploy(id, -60, 60);
        _poke();
        for (uint256 i; i < 3; ++i) {
            _volume(8, 3e18); // friendly trading, the narrow range earns
            _poke();
        }
        uint256 earned = c.getSleeve(id).W;
        assertGt(earned, (WAD * 11) / 10, "grew");

        _removeAll(id);
        _poke(); // opens an epoch with nothing at work
        assertEq(c.getSleeve(id).c, 0);
        uint256 W = c.getSleeve(id).W;

        _deploy(id, -60, 120); // back in right AFTER the epoch opened
        _moveTo(300); // price runs about 6% through the range: a real loss with price moves taken out
        vm.recordLogs();
        _poke();
        int256 x = _lastExcess(id);
        console2.log("score for the epoch, in bps lost:", uint256(-x) / 1e14);
        console2.log("wealth earned, then after the loss:", W, c.getSleeve(id).W);
        assertLt(x, -int256(5e15), "a loss past the clip: counted properly it would take everything c lets it take");
        // a quarter of its allowance was in the pool (the crash limit keeps narrow ranges small), so that much counts
        assertLt(c.getSleeve(id).W, (W * 4) / 5, "and it lost room it had earned");
    }
}
