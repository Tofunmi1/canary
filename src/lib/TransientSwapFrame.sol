// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {PoolId} from "v4-core/types/PoolId.sol";

/// @notice Three-word, pool-keyed EIP-1153 swap frames owned by the calling contract.
/// @dev Different pools may have outstanding frames; overlapping frames for the SAME pool are rejected.
/// Consumption invalidates only the header. Payload is deliberately retained but is NEVER read without a live header.
/// CALL does not share frames; DELEGATECALL does. This is not a general vault reentrancy guard.
library TransientSwapFrame {
    bytes32 internal constant NAMESPACE = keccak256("canary.v2.transient.swap.frame");

    error FrameAlreadyOpen();

    function slot(PoolId id) internal pure returns (bytes32 s) {
        bytes32 ns = NAMESPACE;
        assembly ("memory-safe") {
            mstore(0x00, id)
            mstore(0x20, ns)
            s := keccak256(0x00, 0x40)
        }
    }

    function open(PoolId id, uint160 price, int24 tick, bool zeroForOne, uint256 growth, uint128 liquidity) internal {
        bytes32 s = slot(id);
        uint256 alreadyOpen = uint32(FrameAlreadyOpen.selector);
        assembly ("memory-safe") {
            if tload(s) {
                mstore(0, alreadyOpen)
                revert(0x1c, 4)
            }
            let w := or(shl(255, 1), shl(254, iszero(iszero(zeroForOne))))
            w := or(w, shl(160, and(tick, 0xffffff)))
            w := or(w, and(price, 0xffffffffffffffffffffffffffffffffffffffff))
            tstore(s, w)
            tstore(add(s, 1), growth)
            tstore(add(s, 2), and(liquidity, 0xffffffffffffffffffffffffffffffff))
        }
    }

    function take(PoolId id)
        internal
        returns (bool ok, uint160 price, int24 tick, bool zeroForOne, uint256 growth, uint128 liquidity)
    {
        bytes32 s = slot(id);
        assembly ("memory-safe") {
            let header := tload(s)
            // Assign BOTH branches explicitly so the live path needs no eager zero-return initialization.
            // Do not read payload or execute TSTORE for an empty frame.
            // Empty consumption therefore remains read-only, even when old payload words are retained.
            switch header
            case 0 {
                ok := 0
                price := 0
                tick := 0
                zeroForOne := 0
                growth := 0
                liquidity := 0
            }
            default {
                ok := 1
                price := and(header, 0xffffffffffffffffffffffffffffffffffffffff)
                tick := signextend(2, shr(160, header))
                zeroForOne := and(shr(254, header), 1)
                growth := tload(add(s, 1))
                liquidity := and(tload(add(s, 2)), 0xffffffffffffffffffffffffffffffff)
                // Clear BEFORE any caller can do external work. Reverting this frame journals the clear normally.
                tstore(s, 0)
            }
        }
    }

    function isOpen(PoolId id) internal view returns (bool active) {
        bytes32 s = slot(id);
        assembly ("memory-safe") { active := iszero(iszero(tload(s))) }
    }
}
