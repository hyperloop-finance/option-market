// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IFixing} from "./IFixing.sol";

interface ITermSettlement {
    error OnlyMarket();
    error NotMature();
    error AlreadyFixed();
    event ObservationRecorded(uint64 indexed maturity, uint80 indexed round, uint128 price);
    function market() external view returns (address);
    function oracle() external view returns (IFixing);
    function observation(uint64 maturity) external view returns (bool recorded, uint80 round, uint128 price);
    function record(uint64 maturity, uint80 round) external returns (uint128 price);
}
