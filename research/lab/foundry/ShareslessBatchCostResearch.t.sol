// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {HookFixture, Tok} from "./CanaryHook.t.sol";

// Acts like the hook: does a whole batch of position changes inside ONE unlock and settles the net.
contract BatchProbe is IUnlockCallback {
    IPoolManager m; PoolKey k; Tok t0; Tok t1;
    constructor(IPoolManager m_, PoolKey memory k_, Tok a, Tok b) { m = m_; k = k_; t0 = a; t1 = b; }
    // mode 0: open n lots over [lo,hi]; 1: move each lot to [nlo,nhi] (remove + add); 2: change each lot by delta
    function run(uint8 mode, uint256 n, int24 lo, int24 hi, int24 nlo, int24 nhi, int128 L) external returns (uint256 gas) {
        uint256 g = gasleft(); m.unlock(abi.encode(mode, n, lo, hi, nlo, nhi, L)); gas = g - gasleft();
    }
    function unlockCallback(bytes calldata d) external returns (bytes memory) {
        (uint8 mode, uint256 n, int24 lo, int24 hi, int24 nlo, int24 nhi, int128 L) = abi.decode(d, (uint8, uint256, int24, int24, int24, int24, int128));
        BalanceDelta tot;
        for (uint256 i = 1; i <= n; ++i) {
            bytes32 s = bytes32(i);
            if (mode == 0) { (BalanceDelta c,) = m.modifyLiquidity(k, IPoolManager.ModifyLiquidityParams(lo, hi, int256(L), s), ""); tot = tot + c; }
            else if (mode == 1) {
                (BalanceDelta r,) = m.modifyLiquidity(k, IPoolManager.ModifyLiquidityParams(lo, hi, -int256(L), s), "");
                (BalanceDelta a,) = m.modifyLiquidity(k, IPoolManager.ModifyLiquidityParams(nlo, nhi, int256(L), s), ""); tot = tot + r + a;
            } else { (BalanceDelta c,) = m.modifyLiquidity(k, IPoolManager.ModifyLiquidityParams(lo, hi, int256(L), s), ""); tot = tot + c; }
        }
        _settle(k.currency0, tot.amount0()); _settle(k.currency1, tot.amount1());
        return "";
    }
    function _settle(Currency c, int128 a) internal {
        if (a < 0) { m.sync(c); Tok(Currency.unwrap(c)).transfer(address(m), uint128(-a)); m.settle(); }
        else if (a > 0) m.take(c, address(this), uint128(a));
    }
}

contract ZBatch is HookFixture {
    function test_batch() public {
        BatchProbe p = new BatchProbe(manager, key, t0, t1);
        t0.mint(address(p), 1e30); t1.mint(address(p), 1e30);
        uint256[4] memory ns = [uint256(1), 3, 10, 50];
        for (uint256 j; j < ns.length; ++j) {
            uint256 n = ns[j];
            // isolated lots, each with its own salt; fresh ranges per round so ticks start uninitialised
            int24 off = int24(int256(j) * 1200);
            uint256 gOpen = p.run(0, n, -600 + off, 600 + off, 0, 0, 1e18);
            uint256 gMove = p.run(1, n, -600 + off, 600 + off, -300 + off, 900 + off, 1e18);
            uint256 gTweak = p.run(2, n, -300 + off, 900 + off, 0, 0, 1e16);   // a small weight change in every lot
            console2.log("isolated lots n=", n);
            console2.log("  open all lots, gas:", gOpen);
            console2.log("  move the range for all lots, gas:", gMove);
            console2.log("  small size change in all lots, gas:", gTweak);
        }
        // pooled: one position carrying the same total liquidity
        uint256 gp1 = p.run(0, 1, -600 + 6000, 600 + 6000, 0, 0, 50e18);
        uint256 gp2 = p.run(1, 1, -600 + 6000, 600 + 6000, -300 + 6000, 900 + 6000, 50e18);
        uint256 gp3 = p.run(2, 1, -300 + 6000, 900 + 6000, 0, 0, 5e17);
        console2.log("pooled (one position):");
        console2.log("  open, gas:", gp1);
        console2.log("  move the range, gas:", gp2);
        console2.log("  small size change, gas:", gp3);
    }
}
