// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IToken} from "./IToken.sol";
import {ITermSettlement} from "./ITermSettlement.sol";

/// @notice A vault holds a single whole fill. No discretionary destinations or transfers.
interface ISeriesVault {
    enum Phase {
        Unfunded,
        Active,
        PriceFinalized,
        Claimable,
        Closed
    }
    error OnlyMarket();
    error InvalidPhase();
    error UnfundedReserve();
    event ReserveLocked(uint128 amount);
    event Allocated(uint128 buyerAmount, uint128 writerAmount);
    event Paid(address indexed beneficiary, bool indexed buyerSide, uint128 amount);
    function market() external view returns (address);
    function quote() external view returns (IToken);
    function settlement() external view returns (ITermSettlement);
    function buyer() external view returns (address);
    function writer() external view returns (address);
    function maturity() external view returns (uint64);
    function quantity() external view returns (uint128);
    function strike() external view returns (uint128);
    function reserve() external view returns (uint128);
    function remaining() external view returns (uint128);
    function phase() external view returns (Phase);
    function entitlement(bool buyerSide) external view returns (address to, uint128 amount, bool paid);
    function lock() external;
    function allocate() external returns (uint128 price, uint128 payout);
    function pay(bool buyerSide) external returns (address to, uint128 amount, bool closed);
}
