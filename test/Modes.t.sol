// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {Modes} from "../src/lib/Modes.sol";
import {ICanaryTypes} from "../src/interfaces/ICanaryHook.sol";

contract ModesTest is Test {
    ICanaryTypes.Mode constant N = ICanaryTypes.Mode.Normal;
    ICanaryTypes.Mode constant D = ICanaryTypes.Mode.Degraded;
    ICanaryTypes.Mode constant F = ICanaryTypes.Mode.Frozen;

    uint256 constant MAX_AGE = 2 hours;
    uint256 constant TAU = 2e16;
    uint256 constant FREEZE = 1 hours;
    uint256 constant NOW = 1_000_000;

    function _p() internal pure returns (Modes.Params memory) { return Modes.Params(MAX_AGE, TAU, FREEZE); }

    function _eval(ICanaryTypes.Mode prev, uint256 age, uint256 dev, bool bad, uint256 since)
        internal pure returns (ICanaryTypes.Mode m, uint256 s)
    {
        return Modes.evaluate(prev, age, dev, bad, since, NOW, _p());
    }

    function test_quietIsNormalAndClearsTheClock() public pure {
        (ICanaryTypes.Mode m, uint256 s) = _eval(N, 100, 1e15, false, 0);
        assertEq(uint8(m), uint8(N));
        assertEq(s, 0);
        (m, s) = _eval(D, 100, 1e15, false, 999);
        assertEq(uint8(m), uint8(N));
        assertEq(s, 0);
    }

    function test_ageBoundary() public pure {
        (ICanaryTypes.Mode m,) = _eval(N, MAX_AGE, 0, false, 0);
        assertEq(uint8(m), uint8(N)); // exactly the limit is still fine
        (m,) = _eval(N, MAX_AGE + 1, 0, false, 0);
        assertEq(uint8(m), uint8(D));
    }

    function test_deviationBoundary() public pure {
        (ICanaryTypes.Mode m,) = _eval(N, 0, TAU, false, 0);
        assertEq(uint8(m), uint8(N));
        (m,) = _eval(N, 0, TAU + 1, false, 0);
        assertEq(uint8(m), uint8(D));
    }

    function test_firstSightOfTroubleStartsTheClock() public pure {
        (, uint256 s) = _eval(N, 0, TAU + 1, false, 0);
        assertEq(s, NOW);
        (, s) = _eval(D, 0, TAU + 1, false, 500);
        assertEq(s, 500); // keeps the old start
    }

    function test_freezesWhenDegradedLongerThanTheLimit() public pure {
        (ICanaryTypes.Mode m,) = _eval(D, 0, TAU + 1, false, NOW - FREEZE);
        assertEq(uint8(m), uint8(D)); // exactly freezeAfter is not "longer"
        (m,) = _eval(D, 0, TAU + 1, false, NOW - FREEZE - 1);
        assertEq(uint8(m), uint8(F));
    }

    function test_veryOldFeedFreezesEvenIfNobodyLooked() public pure {
        (ICanaryTypes.Mode m,) = _eval(N, MAX_AGE + FREEZE, 0, false, 0);
        assertEq(uint8(m), uint8(D));
        (m,) = _eval(N, MAX_AGE + FREEZE + 1, 0, false, 0);
        assertEq(uint8(m), uint8(F));
    }

    function test_badFeedFreezesAtOnce() public pure {
        (ICanaryTypes.Mode m, uint256 s) = _eval(N, 0, 0, true, 0);
        assertEq(uint8(m), uint8(F));
        assertEq(s, NOW);
    }

    function test_hysteresis() public pure {
        uint256 between = (TAU * 3) / 4 + 1; // above the exit line, below tau
        (ICanaryTypes.Mode m,) = _eval(N, 0, between, false, 0);
        assertEq(uint8(m), uint8(N)); // was fine, still fine
        (m,) = _eval(D, 0, between, false, NOW - 10);
        assertEq(uint8(m), uint8(D)); // was degraded, not clearly back yet
        (m,) = _eval(D, 0, (TAU * 3) / 4, false, NOW - 10);
        assertEq(uint8(m), uint8(N));
        (m,) = _eval(F, 0, (TAU * 3) / 4, false, 5);
        assertEq(uint8(m), uint8(N)); // frozen comes back the same way
    }

    // worse inputs can never give a better mode (same history on both sides)
    function testFuzz_worseInputsNeverImprove(uint32 age1, uint64 dev1, bool bad1, uint32 dAge, uint64 dDev, bool bad2, uint32 since) public pure {
        uint256 s = bound(since, 0, NOW);
        uint256 a1 = age1;
        uint256 d1 = dev1;
        uint256 a2 = a1 + dAge;
        uint256 d2 = d1 + dDev;
        bool b2 = bad1 || bad2;
        (ICanaryTypes.Mode m1,) = Modes.evaluate(N, a1, d1, bad1, s, NOW, _p());
        (ICanaryTypes.Mode m2,) = Modes.evaluate(N, a2, d2, b2, s, NOW, _p());
        assertGe(uint8(m2), uint8(m1));
    }

    function testFuzz_normalMeansTheClockIsClear(uint32 age, uint64 dev, bool bad, uint32 since, uint8 prev) public pure {
        ICanaryTypes.Mode p = ICanaryTypes.Mode(prev % 3);
        (ICanaryTypes.Mode m, uint256 s) = Modes.evaluate(p, age, dev, bad, bound(since, 0, NOW), NOW, _p());
        if (m == N) assertEq(s, 0);
        else assertGt(s, 0);
    }
}
