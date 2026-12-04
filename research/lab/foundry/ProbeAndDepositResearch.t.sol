// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {HookFixture} from "./CanaryHook.t.sol";

// Research experiment, not part of the test suite: copy into test/ to run (inherits the HookFixture pool setup).
contract ProbeAndDepositResearch is HookFixture {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for *;

    function _mod(int24 lo, int24 hi, int256 dl, bytes32 salt) internal returns (BalanceDelta) {
        return lpRouter.modifyLiquidity(key, IPoolManager.ModifyLiquidityParams(lo, hi, dl, salt), "");
    }
    function _gasMod(string memory label, int24 lo, int24 hi, int256 dl, bytes32 salt) internal returns (BalanceDelta d) {
        uint256 g = gasleft(); d = _mod(lo, hi, dl, salt); console2.log(label, g - gasleft());
    }
    function _inside() internal view returns (uint256 a, uint256 b) { (a, b) = manager.getFeeGrowthInside(key.toId(), -600, 600); }
    function _glob() internal view returns (uint256 a, uint256 b) { (a, b) = manager.getFeeGrowthGlobals(key.toId()); }
    function _small(uint256 trips) internal { for (uint256 i; i < trips; ++i) { _swap(true, 3e19); _swap(false, 3e19); } }

    // ---------- proportional deposits: gas and fee handling on an existing position
    function test_R_addToExisting() public {
        console2.log("--- gas through the test router (router overhead included)");
        _gasMod("open new position (first)", -600, 600, 5e19, bytes32(uint256(1)));
        _gasMod("add to existing position", -600, 600, 1e19, bytes32(uint256(1)));
        _small(3);
        // fees accrue to the position; adding liquidity must hand them back in the returned delta
        (, uint256 f0, uint256 f1) = manager.getPositionInfo(key.toId(), address(lpRouter), -600, 600, bytes32(uint256(1)));
        (uint256 i0, uint256 i1) = _inside();
        uint256 owed0; uint256 owed1;
        unchecked { owed0 = FullMath.mulDiv(i0 - f0, 6e19, 1 << 128); owed1 = FullMath.mulDiv(i1 - f1, 6e19, 1 << 128); }
        BalanceDelta d = _gasMod("add 1e19 more after fees accrued", -600, 600, 1e19, bytes32(uint256(1)));
        BalanceDelta dz = _mod(-600, 600, 0, bytes32(uint256(1)));   // zero change right after: nothing left to collect
        console2.log("estimated uncollected fees (token0, token1):", owed0, owed1);
        console2.log("delta of the add, token0:", int256(d.amount0()));
        console2.log("delta of the add, token1:", int256(d.amount1()));
        console2.log("delta of an immediate zero change, token0:", int256(dz.amount0()));
        console2.log("delta of an immediate zero change, token1:", int256(dz.amount1()));
        _gasMod("remove 20% of the position", -600, 600, -int256(1.2e19), bytes32(uint256(1)));
    }

    // ---------- probe: does a 1-wei position keep a range's fee growth usable after the real position leaves?
    function _scenario(bool withProbe) internal returns (uint256 d0in, uint256 d0glob, uint256 swapGas) {
        _small(3);                                              // global growth is nonzero before the ticks are first initialised
        if (withProbe) { _gasMod("probe: open 1-wei position on new ticks", -600, 600, 1, bytes32(uint256(7))); }
        _gasMod("sleeve: open", -600, 600, 5e19, bytes32(uint256(8)));
        (uint256 in0,) = _inside(); (uint256 g0,) = _glob();
        _small(2);
        _mod(-600, 600, -5e19, bytes32(uint256(8)));            // the sleeve moves away: its own liquidity at these ticks is gone
        _small(2);                                              // price stays inside the range the whole time
        (uint256 in1,) = _inside(); (uint256 g1,) = _glob();
        unchecked { d0in = in1 - in0; d0glob = g1 - g0; }
        // a swap that crosses the upper boundary of the probed range
        uint256 g = gasleft(); _swap(false, 2e21); swapGas = g - gasleft();
    }
    function test_R_probe_keeps_ticks() public {
        (uint256 din, uint256 dg, uint256 sg) = _scenario(true);
        console2.log("WITH probe: inside growth delta:", din);
        console2.log("WITH probe: global growth delta:", dg);
        console2.log("  equal (price in range the whole time)?", din == dg);
        console2.log("  gas of a swap crossing the range boundary:", sg);
    }
    function test_R_noprobe_loses_ticks() public {
        (uint256 din, uint256 dg, uint256 sg) = _scenario(false);
        console2.log("NO probe: inside growth delta:", din);
        console2.log("NO probe: global growth delta:", dg);
        console2.log("  equal?", din == dg);
        console2.log("  gas of a swap crossing the same boundary:", sg);
    }
}
