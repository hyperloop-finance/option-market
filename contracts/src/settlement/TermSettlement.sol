// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IFixing} from "../interfaces/IFixing.sol";
import {ITermSettlement} from "../interfaces/ITermSettlement.sol";

/// @notice One immutable observation per maturity for this market's asset pair and rule.
contract TermSettlement is ITermSettlement {
    struct Observation {
        bool recorded;
        uint80 round;
        uint128 price;
    }
    address public immutable market;
    IFixing public immutable oracle;
    mapping(uint64 => Observation) public observation;

    constructor(IFixing source) {
        market = msg.sender;
        oracle = source;
    }

    function record(uint64 maturity, uint80 round) external returns (uint128 price) {
        if (msg.sender != market) revert OnlyMarket();
        if (block.timestamp < maturity) revert NotMature();
        if (observation[maturity].recorded) revert AlreadyFixed();
        // A source must revert for unavailable/disputed data. Zero is a valid economic price.
        price = oracle.priceAt(maturity, round);
        observation[maturity] = Observation(true, round, price);
        emit ObservationRecorded(maturity, round, price);
    }
}
