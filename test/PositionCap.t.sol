// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// positionLimit() only answers inside a session. positionCap(id) is the same number at rest, which is what a depositor
// can ask for between checks. it has to agree with the session version, or the page would quote a limit the hook wont honour
contract PositionCapTest is Fixture {
    // put on a narrow range, as much as the crash limit allows, and hold both numbers
    function _place(uint32 id) internal {
        Sleeve memory s = c.getSleeve(id);
        int24 lo = -120;
        int24 hi = 120;
        uint256 L = _liqFor(lo, hi, s.idle0, s.idle1);
        try c.run(id, abi.encode(_one(_op(lo, hi, int256(L))))) {}
        catch (bytes memory why) {
            require(bytes4(why) == CanaryBase.OverCap.selector, "other refusal");
            uint256 tried;
            uint256 allowed;
            assembly {
                tried := mload(add(why, 36))
                allowed := mload(add(why, 68))
            }
            L = (L * allowed * 995) / (tried * 1000);
            c.run(id, abi.encode(_one(_op(lo, hi, int256(L)))));
        }
    }

    function test_capAtRestIsPositiveAndAboveWhatIsInThePool() public {
        _boot();
        uint32 id = _open();
        _place(id);

        (uint256 inPositions, uint256 cap, bool ok) = c.positionCap(id);
        assertTrue(ok, "the feed is fine here");
        assertGt(inPositions, 0, "something is in the pool");
        assertGe(cap, inPositions, "the cap cannot be below what is already placed");
    }

    function test_capIsUnusableWithoutAPrice() public {
        _boot();
        uint32 id = _open();
        oracle.setBroken(true);
        (uint256 inPositions, uint256 cap, bool ok) = c.positionCap(id);
        assertFalse(ok, "no price means no answer");
        assertEq(inPositions, 0);
        assertEq(cap, 0);
    }

    // a tight range is what the crash limit actually cuts: the number must show the cut, not the full allowance
    function test_capIsTighterThanTheRecordAloneForANarrowRange() public {
        _boot();
        uint32 id = _open();
        _place(id);
        (, uint256 cap,) = c.positionCap(id);
        // the record alone would allow w0 * W of book nav, which is 1% of the fund with W = 1
        uint256 byRecord = (c.bookNav(0) * 1e16) / 1e18;
        assertLt(cap, byRecord, "the crash limit should be the binding one for a +-1.2% range");
    }
}
