// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

// looks for a create2 salt whose address has exactly the hook flag bits.
// ~1 in 16k salts works so this is quick, forge test does it in a blink
library HookMiner {
    uint160 internal constant FLAG_MASK = 0x3FFF; // the 14 permission bits
    uint256 internal constant MAX_TRIES = 600_000;

    error NoSaltFound();

    // deployer has to be whatever actually runs create2: the test contract in tests,
    // and in a forge script it is the canonical deployer 0x4e59b44847b379578588920cA78FbF26c0B4956C
    function find(address deployer, uint160 flags, bytes memory creationCode, bytes memory constructorArgs)
        internal
        view
        returns (address hookAddress, bytes32 salt)
    {
        bytes32 initHash = keccak256(abi.encodePacked(creationCode, constructorArgs));
        for (uint256 i; i < MAX_TRIES; ++i) {
            address a = addressFor(deployer, bytes32(i), initHash);
            if (uint160(a) & FLAG_MASK == flags && a.code.length == 0) return (a, bytes32(i));
        }
        revert NoSaltFound();
    }

    function addressFor(address deployer, bytes32 salt, bytes32 initHash) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), deployer, salt, initHash)))));
    }
}
