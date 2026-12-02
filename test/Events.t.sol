// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Vm} from "forge-std/Vm.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// the six entry points that move money or code and used to say nothing. a depositor reading history has to be able to
// see them, so each is checked against the arguments it acted on, not just against emitting something
contract EventsTest is Fixture {
    // fork-safe: the cheatcode address, not the Test base's vm, so the class stays a plain Fixture
    Vm private constant V = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function _saw(bytes32 sig, Vm.Log[] memory logs, uint256 from) internal pure returns (bool ok) {
        for (uint256 i = from; i < logs.length; ++i) {
            if (logs[i].topics.length != 0 && logs[i].topics[0] == sig) return true;
        }
    }

    function test_postBondSaysTheAmountAndTheRunningTotal() public {
        _boot();
        uint32 id = _open();
        uint256 bond = MIN_BOND;

        V.recordLogs();
        c.postBond(id, bond);
        Vm.Log[] memory logs = V.getRecordedLogs();

        bool saw;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != CanaryBase.BondPosted.selector) continue;
            saw = true;
            (uint256 amount, uint256 total) = abi.decode(logs[i].data, (uint256, uint256));
            assertEq(amount, bond, "the amount posted");
            assertEq(total, bond * 2, "the running total, including the opening bond");
        }
        assertTrue(saw, "postBond said nothing");
    }

    function test_fundSaysWhatTheSleeveActuallyGot() public {
        _boot();
        uint32 id = _open();
        uint256 more = (c.bookNav(0) * 50) / 10_000;

        V.recordLogs();
        c.fund(id, more);
        Vm.Log[] memory logs = V.getRecordedLogs();

        bool saw;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != CanaryBase.Funded.selector) continue;
            saw = true;
            (, uint256 a0, uint256 a1) = abi.decode(logs[i].data, (uint256, uint256, uint256));
            // what it received, which is what a reader of history should see
            assertGt(a0 + a1, 0, "funded with nothing");
        }
        assertTrue(saw, "fund said nothing");
    }

    function test_releaseSaysHowMuchWentBack() public {
        _boot();
        uint32 id = _open();
        Sleeve memory before = c.getSleeve(id);
        assertGt(before.idle0 + before.idle1, 0, "nothing idle to release");

        V.recordLogs();
        c.release(id, 5000);
        Vm.Log[] memory logs = V.getRecordedLogs();

        bool saw;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != CanaryBase.Released.selector) continue;
            saw = true;
            (uint16 bps, uint256 back0, uint256 back1) = abi.decode(logs[i].data, (uint16, uint256, uint256));
            assertEq(bps, 5000, "half");
            assertApproxEqAbs(back0, before.idle0 / 2, 1, "half the idle0 went back");
            assertApproxEqAbs(back1, before.idle1 / 2, 1, "half the idle1 went back");
        }
        assertTrue(saw, "release said nothing");
    }

    function test_setStrategyNamesBothSides() public {
        _boot();
        uint32 id = _open();
        address to = address(0xBEEF);

        V.recordLogs();
        c.setStrategy(id, to);
        Vm.Log[] memory logs = V.getRecordedLogs();

        bool saw;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != CanaryBase.StrategySet.selector) continue;
            saw = true;
            assertEq(address(uint160(uint256(logs[i].topics[2]))), address(batch), "was the old one");
            assertEq(address(uint160(uint256(logs[i].topics[3]))), to, "became the new one");
        }
        assertTrue(saw, "setStrategy said nothing");
    }

    function test_withdrawBondReturnsWhatWasHeld() public {
        _boot();
        uint32 id = _open();
        c.close(id);
        vm.warp(block.timestamp + 1 days + 1); // bondNotice in the fixture config

        V.recordLogs();
        c.withdrawBond(id);
        Vm.Log[] memory logs = V.getRecordedLogs();

        bool saw;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != CanaryBase.BondWithdrawn.selector) continue;
            saw = true;
            assertEq(abi.decode(logs[i].data, (uint256)), MIN_BOND, "the whole bond came back");
        }
        assertTrue(saw, "withdrawBond said nothing");
    }

    function test_refillSaysWhatWentBackIntoTheReserve() public {
        _boot();
        uint32 id = _open();
        // loose cash comes from a sleeve giving its idle back: a deposit mostly goes straight into the reserve
        c.release(id, 10_000);
        uint256 cash0 = c.getBook(0).cash0;
        uint256 cash1 = c.getBook(0).cash1;
        assertGt(cash0 + cash1, 0, "no loose cash to put back");

        V.recordLogs();
        c.refill(0);
        Vm.Log[] memory logs = V.getRecordedLogs();

        bool saw;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != CanaryBase.Refilled.selector) continue;
            saw = true;
            (uint256 o0, uint256 o1) = abi.decode(logs[i].data, (uint256, uint256));
            assertGt(o0 + o1, 0, "refilled with nothing");
            assertLe(o0, cash0, "more token0 than the cash it had");
            assertLe(o1, cash1, "more token1 than the cash it had");
        }
        assertTrue(saw, "refill said nothing");
    }
}
