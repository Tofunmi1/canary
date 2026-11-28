// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Tok} from "../Fixture.sol";

// an ERC-4626 shaped vault a test can steer: earn, lose, stop paying, stop taking money, misbehave
contract TestVault {
    Tok public immutable assetToken;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint256 public totalSupply;

    bool public paused; // cant pay out. shares still move
    bool public full; // takes no new money
    uint8 public bad; // 1 mints nothing, 2 takes only part, 3 redeem lies about what it paid

    constructor(Tok a) {
        assetToken = a;
    }

    function asset() external view returns (address) {
        return address(assetToken);
    }

    function setPaused(bool v) external {
        paused = v;
    }

    function setFull(bool v) external {
        full = v;
    }

    function setBad(uint8 v) external {
        bad = v;
    }

    function held() public view returns (uint256) {
        return assetToken.balanceOf(address(this));
    }

    // the vault earns: more assets behind the same shares
    function earn(uint256 a) external {
        assetToken.mint(address(this), a);
    }

    function lose(uint256 a) external {
        assetToken.transfer(address(0xdead), a);
    }

    function deposit(uint256 a, address to) external returns (uint256 shares) {
        require(!full, "full");
        uint256 had = held();
        shares = totalSupply == 0 || had == 0 ? a : (a * totalSupply) / had;
        assetToken.transferFrom(msg.sender, address(this), bad == 2 ? a / 2 : a);
        if (bad == 1) return shares;
        balanceOf[to] += shares;
        totalSupply += shares;
    }

    function redeem(uint256 shares, address to, address owner) external returns (uint256 a) {
        require(!paused, "paused");
        require(owner == msg.sender, "owner");
        a = (shares * held()) / totalSupply;
        balanceOf[owner] -= shares;
        totalSupply -= shares;
        assetToken.transfer(to, a);
        if (bad == 3) a *= 10;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}
