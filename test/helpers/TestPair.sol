// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Tok} from "../Fixture.sol";

// a two token receipt a test can steer. it stands for anything that takes and returns both pool tokens: another
// pool's position, a borrow, whatever. shares are pro rata over what it holds
contract TestPair {
    Tok public immutable t0;
    Tok public immutable t1;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint256 public totalSupply;
    bool public paused;
    bool public full;
    uint8 public bad; // 1 redeem pulls tokens from the caller instead of paying

    constructor(Tok a, Tok b) {
        t0 = a;
        t1 = b;
    }

    function pairTokens() external view returns (address, address) {
        return (address(t0), address(t1));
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

    function held() public view returns (uint256, uint256) {
        return (t0.balanceOf(address(this)), t1.balanceOf(address(this)));
    }

    // what happens inside: trade one token for the other at whatever rate the test likes, gains and losses alike
    function shift(int256 d0, int256 d1) external {
        if (d0 > 0) t0.mint(address(this), uint256(d0));
        else if (d0 < 0) t0.transfer(address(0xdead), uint256(-d0));
        if (d1 > 0) t1.mint(address(this), uint256(d1));
        else if (d1 < 0) t1.transfer(address(0xdead), uint256(-d1));
    }

    // the first join takes both in full and mints their sum. later ones take the mix it already holds, up to the maxes
    function join(uint256 max0, uint256 max1, address to) external returns (uint256 shares) {
        require(!full, "full");
        (uint256 h0, uint256 h1) = held();
        uint256 a0 = max0;
        uint256 a1 = max1;
        if (totalSupply == 0) {
            shares = max0 + max1;
        } else {
            uint256 by0 = h0 == 0 ? type(uint256).max : (max0 * totalSupply) / h0;
            uint256 by1 = h1 == 0 ? type(uint256).max : (max1 * totalSupply) / h1;
            shares = by0 < by1 ? by0 : by1;
            a0 = (shares * h0 + totalSupply - 1) / totalSupply;
            a1 = (shares * h1 + totalSupply - 1) / totalSupply;
        }
        if (a0 != 0) t0.transferFrom(msg.sender, address(this), a0);
        if (a1 != 0) t1.transferFrom(msg.sender, address(this), a1);
        balanceOf[to] += shares;
        totalSupply += shares;
    }

    function redeem(uint256 shares, address to, address owner) external returns (uint256) {
        require(!paused, "paused");
        require(owner == msg.sender, "owner");
        (uint256 h0, uint256 h1) = held();
        uint256 a0 = (shares * h0) / totalSupply;
        uint256 a1 = (shares * h1) / totalSupply;
        balanceOf[owner] -= shares;
        totalSupply -= shares;
        if (bad == 1) {
            t0.transferFrom(msg.sender, address(this), 1);
            return 0;
        }
        t0.transfer(to, a0);
        t1.transfer(to, a1);
        return 0;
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
