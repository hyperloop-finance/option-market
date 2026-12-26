// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;
import {BookFixture} from "./BookFixture.sol";
import {HistoricalBTC, MessageTransport, PriceVm} from "../Chainlink.t.sol";
import {IRounds, IFixing} from "../../src/interfaces/IFixing.sol";
import {IPositionManager} from "../../src/interfaces/IUniswapV3.sol";
import {IToken} from "../../src/interfaces/IToken.sol";
import {ChainlinkFixing, CCIPFixing} from "../../src/settlement/ChainlinkFixing.sol";
import {OptionBook} from "../../src/exchange/OptionBook.sol";
import {OptionReserve} from "../../src/exchange/OptionReserve.sol";

contract ChainlinkBookTest is BookFixture {
    function testMaturityRequiresDeliveryAndOneRoundPaysBothWings() external {
        vm.warp(1200);
        expiry = 1500;
        deadline = 1500;
        HistoricalBTC feed_ = new HistoricalBTC();
        MessageTransport router = new MessageTransport();
        ChainlinkFixing source = new ChainlinkFixing(IRounds(address(feed_)), address(router));
        CCIPFixing remote = new CCIPFixing(address(router), address(source));
        book = new OptionBook(
            IPositionManager(address(npm)), IToken(address(btc)), IToken(address(cash)), IFixing(address(remote))
        );
        house = book.clearing();
        fund(bob);
        OptionReserve put = issue(false, 10);
        OptionReserve covered = issue(true, 10);
        uint256 prior = cash.balanceOf(bob);
        vm.warp(1900);
        bytes32[] memory keys = new bytes32[](2);
        keys[0] = key(false);
        keys[1] = key(true);
        uint80[] memory rounds = new uint80[](2);
        (rounds[0],) = source.locate(expiry);
        vm.expectRevert();
        vm.prank(bob);
        book.claimAll(keys, rounds);
        require(!put.fixedPrice() && !covered.fixedPrice() && house.lockedQuote() == 800e6);
        PriceVm(address(vm)).deal(address(this), 100);
        source.relay{value: 100}(address(remote), expiry, rounds[0]);
        router.deliver();
        vm.prank(bob);
        require(book.claimAll(keys, rounds) == 2);
        require(cash.balanceOf(bob) == prior + 309_970_000);
        require(put.fixing() == 49_003e6 && put.fixing() == covered.fixing());
        require(covered.longPool() == 0);
        book.claim(keys[0], alice, false);
        book.claim(keys[1], alice, false);
        require(house.lockedQuote() == 0 && house.lockedBase() == 0 && btc.balanceOf(alice) == 1_000_000);
    }
}
