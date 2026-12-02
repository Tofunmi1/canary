// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {TickMath} from "v4-core/libraries/TickMath.sol";
import {Vm} from "forge-std/Vm.sol";

import {CanaryBase} from "../src/CanaryBase.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// the lease: a curator who trades the book's money away pays for it out of the bond at close, instead of taking the
// bond back after the notice window. cumG is the dollars the sleeve is behind the passive benchmark over its whole
// life, and close settles a negative cumG against the bond.
contract LeaseTest is Fixture {
    // sell all the sleeve's token1, buy it straight back: burns one swap fee each way. the same trade the repeated
    // loss test uses.
    function _trip(uint32 id) internal {
        Sleeve memory s = c.getSleeve(id);
        c.run(id, abi.encode(_one(_swapOp(false, -int256(s.idle1), TickMath.MAX_SQRT_PRICE - 1))));
        uint256 got0 = c.getSleeve(id).idle0 - s.idle0;
        c.run(id, abi.encode(_one(_swapOp(true, -int256(got0), TickMath.MIN_SQRT_PRICE + 1))));
    }

    function _lease(bytes32 sig) internal returns (uint256 owed, uint256 slashed, uint256 forgiven) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != sig) continue;
            (owed, slashed, forgiven) = abi.decode(logs[i].data, (uint256, uint256, uint256));
        }
    }

    function test_aCumulativeLossIsTakenFromTheBondAtClose() public {
        uint32 id = _open();
        _poke();
        uint256 bond0 = c.getSleeve(id).bond;
        assertEq(bond0, MIN_BOND);

        _trip(id);
        _poke(); // score it: the sleeve falls behind the benchmark
        int256 g = c.getSleeve(id).cumG;
        assertLt(g, 0, "behind the passive benchmark");
        uint256 owed = uint256(-g);

        vm.recordLogs();
        c.close(id);
        Sleeve memory s = c.getSleeve(id);
        uint256 paid = bond0 - s.bond;
        assertEq(paid, owed < bond0 ? owed : bond0, "the bond paid the shortfall");
        (uint256 evOwed,, uint256 evForgiven) = _lease(keccak256("LeaseSettled(uint32,uint256,uint256,uint256)"));
        assertEq(evOwed, owed);
        assertEq(evForgiven, 0);
        _assertSolvent();
    }

    function test_aGainfulCloseKeepsTheWholeBond() public {
        uint32 id = _open();
        _deploy(id, -60, 60);
        _poke();
        _volume(6, 3e18);
        _poke();
        assertGt(c.getSleeve(id).cumG, 0, "ahead of the passive benchmark");
        uint256 bond0 = c.getSleeve(id).bond;

        vm.recordLogs();
        c.close(id);
        assertEq(c.getSleeve(id).bond, bond0, "no shortfall, no slash");
        (,, uint256 forgiven) = _lease(keccak256("LeaseSettled(uint32,uint256,uint256,uint256)"));
        assertEq(forgiven, 0);
        _assertSolvent();
    }

    function test_fundingAndReleasingAreNotALoss() public {
        uint32 id = _open();
        _poke();
        c.fund(id, 1e18);
        c.release(id, 5000);
        vm.recordLogs();
        c.close(id);
        assertEq(c.getSleeve(id).bond, MIN_BOND, "flows are not a shortfall");
        (,, uint256 forgiven) = _lease(keccak256("LeaseSettled(uint32,uint256,uint256,uint256)"));
        assertEq(forgiven, 0);
        _assertSolvent();
    }

    function test_aShortfallBiggerThanTheBondIsForgivenNotHidden() public {
        uint32 id = _open();
        _poke();
        for (uint256 i; i < 8; ++i) _trip(id); // leak is wide in this test, so all eight go through
        _poke();
        assertLt(c.getSleeve(id).cumG, -int256(MIN_BOND), "lost more than the bond covers");
        uint256 owed = uint256(-c.getSleeve(id).cumG);

        vm.recordLogs();
        c.close(id);
        Sleeve memory s = c.getSleeve(id);
        assertEq(s.bond, 0, "the whole bond goes");
        (uint256 evOwed, uint256 evSlashed, uint256 evForgiven) =
            _lease(keccak256("LeaseSettled(uint32,uint256,uint256,uint256)"));
        assertEq(evOwed, owed);
        assertEq(evSlashed, MIN_BOND);
        assertEq(evForgiven, owed - MIN_BOND, "the rest is stated, not hidden");
        _assertSolvent();
    }

    function _cfg() internal pure override returns (Config memory c) {
        c = super._cfg();
        c.leak = 1e18; // let the test lose more than one epoch's usual cap
    }
}
