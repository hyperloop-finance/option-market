// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

/// @notice USDC prices are six-decimal atoms per whole BTC. One lot is 0.001 BTC.
/// Bid makers escrow the whole premium. Write makers authorize V3 withdrawal.
/// Resale makers reserve existing long lots, without changing pool collateral.
enum Side {
    Bid,
    Write,
    Resale
}
enum Policy {
    Limit,
    FillOrKill,
    ImmediateOrCancel
}

struct Series {
    uint64 expiry;
    uint64 strike;
    bool isCall;
}

struct Request {
    Series series;
    Side side;
    uint64 price;
    uint32 lots;
    uint64 deadline;
    uint256 tokenId;
    uint128 liquidityPerLot;
    address counterparty;
}

struct LimitOrder {
    address maker;
    Request request;
    uint32 remaining;
    uint64 postedAt;
    bool cancelled;
}

struct Trade {
    bytes32 key;
    uint256 makerOrder;
    uint256 otherOrder;
    address buyer;
    address seller;
    uint64 price;
    uint32 lots;
    uint64 filledAt;
    bool resale;
    bool buyerTook;
}

error InvalidTerms();
error NotFillable();
error NotAuthorized();
error InvalidSource();
error InsufficientLots();
error InvalidPhase();
error InexactFunding();
error Reentrant();
error BadPage();
