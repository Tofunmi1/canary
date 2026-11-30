// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

// lab token. only the lab can mint, so a strategy cant print itself a good result
contract LabTok {
    address public immutable lab;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    constructor() { lab = msg.sender; }

    function mint(address to, uint256 a) external {
        require(msg.sender == lab, "only the lab mints");
        balanceOf[to] += a;
    }
    function approve(address s, uint256 a) external returns (bool) { allowance[msg.sender][s] = a; return true; }
    function transfer(address to, uint256 a) external returns (bool) { balanceOf[msg.sender] -= a; balanceOf[to] += a; return true; }
    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        if (allowance[f][msg.sender] != type(uint256).max) allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}

// two prices. `truth` is where the market really is: arbitrage, venues and the scoring use it. `sqrtP` is the
// ORACLE a strategy gets to see: on a replay day it is what Chainlink had actually posted by that block
contract LabFeed {
    address public immutable lab;
    uint160 public sqrtP;
    uint160 internal real;
    mapping(address => bool) internal insider;

    constructor() {
        lab = msg.sender;
        insider[msg.sender] = true;
    }

    modifier onlyLab() {
        require(msg.sender == lab);
        _;
    }

    function allow(address a) external onlyLab {
        insider[a] = true;
    }

    // not for strategies
    function truth() external view returns (uint160) {
        require(insider[msg.sender], "strategies see the oracle only");
        return real;
    }

    // both at once. for tests
    function set(uint160 p) external onlyLab {
        real = p;
        sqrtP = p;
    }

    function setTruth(uint160 p) external onlyLab {
        real = p;
    }

    function publish(uint160 p) external onlyLab {
        sqrtP = p;
    }
}
