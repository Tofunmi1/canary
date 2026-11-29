// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPair} from "../../interfaces/IVault.sol";

// base for a PAIR receipt: shares anyone can hold over a position that takes and gives back both pool tokens.
// shares are pro rata over everything the wrapper has, so joining and leaving never move value between holders,
// whatever the price is doing: you bring (or take) the same fraction of every part.
// NOT part of the core. each one needs its own review before an admin approves it
abstract contract PairShares is IPair {
    address public immutable token0;
    address public immutable token1;

    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    uint256 transient entered;

    event Transfer(address indexed from, address indexed to, uint256 amount);
    event Approval(address indexed owner, address indexed spender, uint256 amount);

    error Reentered();
    error NothingToJoin();
    error NotYours();

    modifier once() {
        if (entered != 0) revert Reentered();
        entered = 1;
        _;
        entered = 0;
    }

    constructor(address t0, address t1) {
        token0 = t0;
        token1 = t1;
    }

    function pairTokens() external view returns (address, address) {
        return (token0, token1);
    }

    // ---- shares. plain transfers, nothing can gate or freeze them: exits in canary depend on that

    function transfer(address to, uint256 a) external returns (bool) {
        _move(msg.sender, to, a);
        return true;
    }

    function approve(address spender, uint256 a) external returns (bool) {
        allowance[msg.sender][spender] = a;
        emit Approval(msg.sender, spender, a);
        return true;
    }

    function transferFrom(address from, address to, uint256 a) external returns (bool) {
        if (allowance[from][msg.sender] != type(uint256).max) allowance[from][msg.sender] -= a;
        _move(from, to, a);
        return true;
    }

    function _move(address from, address to, uint256 a) private {
        balanceOf[from] -= a;
        balanceOf[to] += a;
        emit Transfer(from, to, a);
    }

    // ---- join and redeem

    function join(uint256 max0, uint256 max1, address receiver) external once returns (uint256 shares) {
        shares = _enter(max0, max1);
        if (shares == 0) revert NothingToJoin();
        totalSupply += shares;
        balanceOf[receiver] += shares;
        emit Transfer(address(0), receiver, shares);
    }

    // same shape as ERC-4626 redeem so the hook has one way to take anything out. both tokens go to `to`
    function redeem(uint256 shares, address to, address owner) external once returns (uint256) {
        if (owner != msg.sender) revert NotYours();
        uint256 supply = totalSupply;
        balanceOf[owner] -= shares;
        totalSupply = supply - shares;
        emit Transfer(owner, address(0), shares);
        _leave(shares, supply, to);
        return 0;
    }

    // pull what is needed from msg.sender (never more than the maxes), return the shares it is worth
    function _enter(uint256 max0, uint256 max1) internal virtual returns (uint256 shares);

    // send `to` its shares/supply of everything
    function _leave(uint256 shares, uint256 supply, address to) internal virtual;

    // ---- token helpers

    function _bal(address t) internal view returns (uint256) {
        (bool ok, bytes memory r) = t.staticcall(abi.encodeWithSignature("balanceOf(address)", address(this)));
        require(ok);
        return abi.decode(r, (uint256));
    }

    function _send(address t, address to, uint256 a) internal {
        if (a != 0) _call(t, abi.encodeWithSignature("transfer(address,uint256)", to, a));
    }

    function _pull(address t, uint256 a) internal {
        if (a != 0) _call(t, abi.encodeWithSignature("transferFrom(address,address,uint256)", msg.sender, address(this), a));
    }

    function _approve(address t, address spender, uint256 a) internal {
        _call(t, abi.encodeWithSignature("approve(address,uint256)", spender, a));
    }

    function _call(address t, bytes memory data) private {
        (bool ok, bytes memory r) = t.call(data);
        require(ok && (r.length == 0 || abi.decode(r, (bool))), "token");
    }

    function _up(uint256 a, uint256 num, uint256 den) internal pure returns (uint256) {
        return (a * num + den - 1) / den;
    }
}
