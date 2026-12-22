// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ITermMarket} from "../interfaces/ITermMarket.sol";

library EventsLib {
    event MarketCreated(
        address indexed manager, address underlying, address quote, address indexed oracle, address indexed settlement
    );
    event Listed(uint256 indexed id, address indexed writer, uint256 indexed tokenId);
    event TermsRecorded(
        uint256 indexed id,
        bytes32 indexed instrument,
        address restrictedTo,
        uint128 liquidity,
        uint128 quantity,
        uint128 strike,
        uint128 premium,
        uint64 maturity,
        uint64 deadline,
        uint128 reserve
    );
    event Cancelled(uint256 indexed id);
    event NonceConsumed(address indexed writer, uint256 indexed nonce);
    event SignedOrderFilled(uint256 indexed id, bytes32 indexed digest, uint256 nonce);
    event Filled(uint256 indexed id, address indexed buyer, uint128 reserve, uint128 premium);
    event Converted(
        uint256 indexed id,
        address indexed vault,
        uint256 principal,
        uint128 priorBase,
        uint128 priorQuote,
        uint128 remainingLiquidity,
        uint128 owedBase,
        uint128 owedQuote
    );
    event PriceFinalized(uint256 indexed id, uint80 round, uint128 price, uint128 payout);
    event Claimed(uint256 indexed id, address indexed recipient, bool buyerSide, uint128 amount);

    function terms(uint256 id, bytes32 instrument, ITermMarket.Order storage o) internal {
        emit Listed(id, o.writer, o.tokenId);
        emit TermsRecorded(
            id,
            instrument,
            o.restrictedTo,
            o.liquidity,
            o.quantity,
            o.strike,
            o.premium,
            o.maturity,
            o.deadline,
            o.reserve
        );
    }
}
