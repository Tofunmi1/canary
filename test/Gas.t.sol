// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {Fixture} from "./Fixture.sol";
import {BatchStrategy} from "../src/periphery/BatchStrategy.sol";
import "../src/lib/Types.sol";

// numbers, not assertions. run with -vv
contract GasTest is Fixture {
    function _g(string memory n, uint256 before) internal view {
        console2.log(n, before - gasleft());
    }

    /// forge-config: default.isolate = true
    function test_gas() public {
        _boot();
        uint256 g = gasleft();
        uint32 first = c.openSleeve(0, address(batch), 3e18, MIN_BOND);
        _g("openSleeve (first)          :", g);
        _deploy(first, -300, 300);
        for (int24 i = 2; i <= 5; ++i) {
            uint32 id = c.openSleeve(0, address(batch), 3e18, MIN_BOND);
            _deploy(id, -300 * i, 300 * i);
        }
        _volume(2, 2e19);
        vm.warp(vm.getBlockTimestamp() + 10 minutes);
        _syncOracle();
        g = gasleft();
        c.poke();
        _g("poke, 5 sleeves (first)     :", g);
        _volume(2, 2e19);
        vm.warp(vm.getBlockTimestamp() + 10 minutes);
        _syncOracle();
        g = gasleft();
        c.poke();
        _g("poke, 5 sleeves (steady)    :", g);

        _volume(1, 2e19);
        _syncOracle();
        _fundUser(address(0xB0B));
        vm.startPrank(address(0xB0B));
        g = gasleft();
        c.deposit(0, 1e18, type(uint128).max, type(uint128).max, address(0xB0B));
        _g("deposit, 5 sleeves          :", g);
        g = gasleft();
        c.exit(0, 5e17, address(0xB0B));
        _g("exit, 5 sleeves             :", g);
        vm.stopPrank();

        _syncOracle();
        Sleeve memory s = c.getSleeve(1);
        g = gasleft();
        c.run(1, abi.encode(_one(_op(s.ranges[0].lo, s.ranges[0].hi, -int256(uint256(s.ranges[0].L))))));
        _g("session: remove a range     :", g);
        s = c.getSleeve(1);
        bytes memory add = abi.encode(_one(_op(-240, 240, int256(_liqFor(-240, 240, s.idle0, s.idle1)))));
        g = gasleft();
        c.run(1, add);
        _g("session: add a range        :", g);
        _syncOracle();
        s = c.getSleeve(3);
        BatchStrategy.Op[] memory mv = new BatchStrategy.Op[](2);
        mv[0] = _op(s.ranges[0].lo, s.ranges[0].hi, -int256(uint256(s.ranges[0].L)));
        mv[1] = _op(-480, 480, int256(uint256(s.ranges[0].L)));
        g = gasleft();
        c.run(3, abi.encode(mv));
        _g("session: move a range       :", g);
        g = gasleft();
        c.fund(2, 1e17);
        _g("fund                        :", g);
        g = gasleft();
        c.close(5);
        _g("close                       :", g);
    }

    // how the hourly poke grows with the number of live sleeves, with one range each and then six each (the most one may hold).
    // this is why the slot count is capped
    function _scale(uint256 ranges) internal {
        _boot();
        uint256[5] memory cost;
        for (uint256 n = 1; n <= 5; ++n) {
            uint32 id = c.openSleeve(0, address(batch), 3e18, MIN_BOND);
            for (uint256 r = 1; r <= ranges; ++r) _deploy(id, -int24(int256(120 * (n + r))), int24(int256(120 * (n + r))));
            for (uint256 k; k < 2; ++k) {
                _volume(2, 2e19);
                vm.warp(vm.getBlockTimestamp() + 10 minutes);
                _syncOracle();
                uint256 g = gasleft();
                c.poke();
                cost[n - 1] = g - gasleft();
            }
            console2.log(ranges == 1 ? "1 range each, sleeves:" : "6 ranges each, sleeves:", n);
            console2.log("   poke gas (steady)   :", cost[n - 1]);
        }
    }

    /// forge-config: default.isolate = true
    function test_pokeScalesWithSleevesOneRangeEach() public {
        _scale(1);
    }

    /// forge-config: default.isolate = true
    function test_pokeScalesWithSleevesSixRangesEach() public {
        _scale(6);
    }
}
