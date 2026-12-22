// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

interface IToken {
    function balanceOf(address) external view returns (uint256);
    function decimals() external view returns (uint8);
    function transfer(address, uint256) external returns (bool);
    function transferFrom(address, address, uint256) external returns (bool);
}
