// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {CanaryBase} from "../src/CanaryBase.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// a manager who trades back and forth, losing the sleeve a swap fee each time. two things must hold: the record
// falls, and however many times they start over, the fund only loses so much a day
contract RepeatedLossTest is Fixture {
    uint256 constant PER_DAY = 5e13; // 0.005% of the fund

    function _cfg() internal pure override returns (Config memory c) {
        c = super._cfg();
        c.runLossPerDay = PER_DAY;
        c.leak = 5e17; // the per period limit out of the way, so what stops things here is the daily one
    }

    // sell all the sleeve's token1, buy it straight back
    function trip(uint32 id) external {
        require(msg.sender == address(this));
        Sleeve memory s = c.getSleeve(id);
        c.run(id, abi.encode(_one(_swapOp(false, -int256(s.idle1), TickMath.MAX_SQRT_PRICE - 1))));
        uint256 got0 = c.getSleeve(id).idle0 - s.idle0;
        c.run(id, abi.encode(_one(_swapOp(true, -int256(got0), TickMath.MIN_SQRT_PRICE + 1))));
    }

    // until the contracts say no
    function _churn(uint32 id, uint256 most) internal returns (uint256 done) {
        for (; done < most; ++done) {
            try this.trip(id) {}
            catch {
                break;
            }
        }
    }

    function _perUnit() internal view returns (uint256) {
        return (c.bookNav(0) * 1e18) / c.getBook(0).units;
    }

    // the most that may be counted over a stretch of time: one day's worth saved up, plus what refills
    function _most(uint256 secs) internal pure returns (uint256) {
        return PER_DAY + (PER_DAY * secs) / 1 days;
    }

    function test_losingWithNothingInThePoolNowLowersTheRecord() public {
        uint32 id = _open(); // never places anything
        _poke();
        assertGt(_churn(id, 3), 0);
        _poke();
        assertLt(c.getSleeve(id).W, WAD / 2, "the record fell hard");
    }

    function test_doingItAgainAndAgainIsCappedPerDay() public {
        uint32 id = _open();
        _poke();
        uint256 before = _perUnit();
        uint256 start = vm.getBlockTimestamp();
        for (uint256 i; i < 50; ++i) {
            _churn(id, 3);
            _poke();
            Sleeve memory s = c.getSleeve(id);
            uint256 room = (c.bookNav(0) * s.W) / WAD / 100;
            uint256 v = c.sleeveValue(id);
            if (room > v + 1e15) c.fund(id, room - v - 1e15);
        }
        uint256 lost = ((before - _perUnit()) * WAD) / before;
        console2.log("fund lost, in millionths", lost / 1e12, "limit", _most(vm.getBlockTimestamp() - start) / 1e12);
        assertLe(lost, _most(vm.getBlockTimestamp() - start));
    }

    function test_closingAndStartingOverDoesNotResetTheLimit() public {
        _boot();
        uint256 before = _perUnit();
        uint256 start = vm.getBlockTimestamp();
        uint256 trips;
        for (uint256 i; i < 20; ++i) {
            uint32 id = _open(); // a brand new record every time
            trips += _churn(id, 10);
            c.close(id);
            vm.warp(vm.getBlockTimestamp() + 10 minutes);
            _syncOracle();
        }
        uint256 lost = ((before - _perUnit()) * WAD) / before;
        console2.log("trips that got through", trips, "fund lost, in millionths", lost / 1e12);
        assertLe(lost, _most(vm.getBlockTimestamp() - start));
    }

    function test_theLimitRefills() public {
        uint32 id = _open();
        _churn(id, 20);
        assertEq(_churn(id, 1), 0, "used up");
        vm.warp(vm.getBlockTimestamp() + 1 days);
        _syncOracle();
        assertGt(_churn(id, 1), 0, "a day later it works again");
    }

    function test_theRefusalSaysWhy() public {
        uint32 id = _open();
        _churn(id, 20);
        try this.trip(id) {
            revert("went through");
        } catch (bytes memory why) {
            assertEq(bytes4(why), CanaryBase.RunLossLimit.selector);
        }
    }

    function test_gettingOutAlwaysWorks() public {
        uint32 id = _open();
        _deploy(id, -600, 600);
        uint32 other = c.openSleeve(0, address(batch), 4.7e18, MIN_BOND);
        _churn(other, 20); // somebody else used up the fund's limit
        assertEq(_churn(other, 1), 0);
        _removeAll(id); // taking positions out is never refused
        assertEq(c.getSleeve(id).ranges.length, 0);
        _poke();
        c.close(id);
        c.close(other);
        c.exit(0, c.getBook(0).units / 10, address(this));
        _assertSolvent();
    }
}
