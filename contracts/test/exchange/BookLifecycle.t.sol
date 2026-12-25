// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {BookFixture} from "./BookFixture.sol";
import {OptionReserve} from "../../src/exchange/OptionReserve.sol";
import {OptionMath} from "../../src/exchange/OptionMath.sol";
import {OptionLens} from "../../src/exchange/OptionLens.sol";
import {TestnetIndex} from "../../src/testnet/TestnetIndex.sol";
import {
    Request,
    LimitOrder,
    Series,
    Side,
    Policy,
    InvalidTerms,
    NotFillable,
    NotAuthorized,
    InvalidSource,
    InsufficientLots,
    InexactFunding,
    InvalidPhase,
    BadPage
} from "../../src/exchange/BookTypes.sol";

contract BookLifecycleTest is BookFixture {
    function testPutPaperAndCoveredCallUseOneFixing() external {
        OptionReserve put = issue(false, 1000);
        OptionReserve call_ = issue(true, 1000);
        require(address(put) != address(call_) && put.outstanding() == 80_000e6 && call_.outstanding() == 1e8);
        require(house.lockedBase() == 1e8 && house.lockedQuote() == 80_000e6);
        require(cash.balanceOf(alice) == INITIAL + 6_000e6 && cash.balanceOf(bob) == INITIAL - 6_000e6);
        bytes32 a = key(false);
        bytes32 b = key(true);
        vm.expectRevert();
        book.finalize(a, 1);
        vm.warp(expiry);
        feed.pause(true);
        vm.expectRevert();
        book.finalize(a, 1);
        require(put.outstanding() == 80_000e6 && call_.outstanding() == 1e8);
        feed.pause(false);
        book.finalize(a, 1);
        feed.set(160_000e6);
        book.settleAndClaim(b, 0, alice, false);
        require(put.fixing() == 50_000e6 && call_.fixing() == 50_000e6 && btc.balanceOf(alice) == 1e8);
        require(put.longPool() == 30_000e6 && call_.longPool() == 0);
        vm.prank(dan);
        book.claim(a, bob, true);
        require(cash.balanceOf(bob) == INITIAL + 24_000e6);
        book.claim(a, alice, false);
        book.claim(b, bob, true);
        require(cash.balanceOf(alice) == INITIAL + 56_000e6 && house.lockedBase() == 0 && house.lockedQuote() == 0);
        vm.expectRevert(InvalidPhase.selector);
        book.claim(b, bob, true);
        vm.expectRevert(InvalidPhase.selector);
        book.finalize(b, 1);
    }

    function testCoveredCallInBTCAndOTMPut() external {
        OptionReserve call_ = issue(true, 1000);
        OptionReserve put = issue(false, 1000);
        feed.set(100_000e6);
        vm.warp(expiry);
        book.settleAndClaim(key(true), 1, bob, true);
        require(call_.longPool() == 20_000_000 && btc.balanceOf(bob) == 20_000_000);
        book.claim(key(true), alice, false);
        require(btc.balanceOf(alice) == 80_000_000 && btc.balanceOf(address(call_)) == 0);
        book.settleAndClaim(key(false), 1, bob, true);
        book.claim(key(false), alice, false);
        require(put.longPool() == 0 && cash.balanceOf(address(put)) == 0);
        OptionLens reader = new OptionLens(book);
        bytes32[] memory ids = new bytes32[](2);
        ids[0] = key(true);
        ids[1] = key(false);
        OptionLens.WalletRow[] memory holders = reader.positions(bob, ids);
        OptionLens.WalletRow[] memory writers = reader.positions(alice, ids);
        require(holders[0].longPaid && holders[0].longReceived == 20_000_000 && holders[0].longDue == 0);
        require(holders[1].longPaid && holders[1].longReceived == 0 && holders[1].longDue == 0);
        require(writers[0].shortPaid && writers[0].shortReceived == 80_000_000 && writers[0].shortDue == 0);
        require(writers[1].shortPaid && writers[1].shortReceived == 80_000e6 && writers[1].shortDue == 0);
    }

    function testPartialMultiplePricesAndRestingRemainder() external {
        Request memory w = write(alice, false, 6, 2500e6);
        uint256 first = post(alice, w);
        uint256 second = post(chris, write(chris, false, 4, 3000e6));
        uint256[] memory ids = new uint256[](2);
        ids[0] = first;
        ids[1] = second;
        Request memory bid = request(Side.Bid, false, 12, 3100e6);
        vm.prank(bob);
        (uint256 open, uint32 filled) = book.submit(bid, ids, Policy.Limit);
        require(filled == 10 && open == 3 && book.escrowed() == 6_200_000 && cash.balanceOf(address(book)) == 6_200_000);
        require(book.tradeCount() == 2 && book.seriesCount() == 1 && book.listingOf(w.tokenId) == 0);
        require(cash.balanceOf(alice) == INITIAL + 15e6 && cash.balanceOf(chris) == INITIAL + 12e6);
        require(cash.balanceOf(bob) == INITIAL - 33_200_000 && house.lockedQuote() == 800e6);
        (,,, uint128 left, uint128 owed, uint128 other) = npm.nft(w.tokenId);
        require(left == 0 && owed == 7 + 6 && other == 13);
        take(dan, write(dan, false, 1, 3000e6), open);
        require(
            book.order(open).remaining == 1 && book.escrowed() == 3_100_000
                && cash.balanceOf(dan) == INITIAL + 3_100_000
        );
        vm.prank(bob);
        book.cancel(one(open));
        require(book.escrowed() == 0 && cash.balanceOf(bob) == INITIAL - 30_100_000);
        require(book.order(open).cancelled && book.order(open).remaining == 1);
        require(book.available(key(false), bob) == 11);
    }

    function testFOKExactOrRollbackAndIOCNoRest() external {
        uint256 id = post(alice, write(alice, true, 2, 1000e6));
        Request memory bid = request(Side.Bid, true, 5, 1000e6);
        vm.expectRevert(NotFillable.selector);
        take(bob, bid, id);
        require(book.tradeCount() == 0 && book.order(id).remaining == 2 && house.lockedBase() == 0);
        vm.prank(bob);
        (uint256 posted, uint32 matched) = book.submit(bid, one(id), Policy.ImmediateOrCancel);
        require(matched == 2 && posted == 0 && book.escrowed() == 0 && book.orderCount() == 1);
        require(cash.balanceOf(bob) == INITIAL - 2e6 && house.lockedBase() == 200_000);
    }

    function testCrossAtEarlierAskRefundsBuyer() external {
        uint256 ask = post(alice, write(alice, true, 8, 2500e6));
        uint256 bid = post(bob, request(Side.Bid, true, 10, 3000e6));
        vm.expectRevert(NotFillable.selector);
        book.cross(bid, ask);
        vm.prank(chris);
        book.cross(ask, bid);
        require(book.escrowed() == 6e6 && cash.balanceOf(address(book)) == 6e6);
        require(cash.balanceOf(alice) == INITIAL + 20e6 && cash.balanceOf(bob) == INITIAL - 26e6);
        require(cash.balanceOf(chris) == INITIAL && book.order(bid).remaining == 2);
        uint256 two = post(dan, write(dan, true, 3, 2600e6));
        book.cross(bid, two);
        require(book.escrowed() == 0 && book.trade(2).price == 3000e6 && cash.balanceOf(dan) == INITIAL + 6e6);
        require(book.order(two).remaining == 1 && book.available(key(true), bob) == 10);
    }

    function testResaleNeverUnlocksWriterOrSpendsReservedLots() external {
        OptionReserve v = issue(true, 10);
        bytes32 k = key(true);
        uint256 sale = post(bob, request(Side.Resale, true, 6, 3500e6));
        require(book.available(k, bob) == 4 && book.reservedLong(k, bob) == 6);
        vm.expectRevert(InsufficientLots.selector);
        post(bob, request(Side.Resale, true, 5, 3100e6));
        take(chris, request(Side.Bid, true, 4, 3500e6), sale);
        require(book.available(k, bob) == 4 && book.reservedLong(k, bob) == 2 && book.available(k, chris) == 4);
        require(cash.balanceOf(bob) == INITIAL - 16e6 && v.totalLots() == 10 && v.outstanding() == 1_000_000);
        uint256 bid = post(dan, request(Side.Bid, true, 6, 4000e6));
        book.cross(sale, bid);
        take(bob, request(Side.Resale, true, 4, 3900e6), bid);
        require(book.available(k, bob) == 0 && book.available(k, dan) == 6 && v.totalLots() == 10);
        require(book.escrowed() == 0 && v.outstanding() == 1_000_000 && house.lockedBase() == 1_000_000);
        feed.set(111_111e6);
        vm.warp(expiry);
        book.settleAndClaim(k, 1, dan, true);
        vm.expectRevert(InvalidPhase.selector);
        book.claim(k, bob, true);
        book.claim(k, alice, false);
        book.claim(k, chris, true);
        require(btc.balanceOf(chris) + btc.balanceOf(dan) == v.longPool());
        require(btc.balanceOf(alice) + v.longPool() == 1_000_000 && house.lockedBase() == 0);
    }

    function testRestingResaleCannotBlockMaturedPayment() external {
        issue(false, 3);
        uint256 id = post(bob, request(Side.Resale, false, 3, 1000e6));
        vm.warp(expiry);
        book.settleAndClaim(key(false), 1, bob, true);
        require(cash.balanceOf(bob) == INITIAL + 81e6);
        vm.prank(chris);
        book.cancel(one(id));
        require(book.reservedLong(key(false), bob) == 0);
    }

    function testReplaceRequiresUnchangedSizeAndReturnsEscrow() external {
        Request memory bid = request(Side.Bid, false, 5, 3000e6);
        uint256 id = post(bob, bid);
        take(alice, write(alice, false, 1, 3000e6), id);
        bid.lots = 2;
        vm.prank(bob);
        vm.expectRevert(NotAuthorized.selector);
        book.replace(id, 5, bid, new uint256[](0), Policy.Limit);
        vm.prank(bob);
        (uint256 replaced,) = book.replace(id, 4, bid, new uint256[](0), Policy.Limit);
        require(book.order(id).cancelled && book.order(replaced).remaining == 2 && book.escrowed() == 6e6);
        require(cash.balanceOf(bob) == INITIAL - 9e6);
        vm.prank(chris);
        vm.expectRevert(NotAuthorized.selector);
        book.cancel(one(replaced));
        vm.warp(deadline);
        require(!book.executable(replaced));
        vm.prank(chris);
        book.cancel(one(replaced));
        require(cash.balanceOf(bob) == INITIAL - 3e6 && cash.balanceOf(chris) == INITIAL && book.escrowed() == 0);
        vm.expectRevert(NotFillable.selector);
        book.cancel(one(replaced));
    }

    function testSeriesCounterpartyLimitAndSourceGates() external {
        Request memory w = write(alice, false, 5, 3000e6);
        w.counterparty = bob;
        uint256 id = post(alice, w);
        Request memory bid = request(Side.Bid, false, 2, 3000e6);
        vm.expectRevert(NotFillable.selector);
        take(chris, bid, id);
        vm.expectRevert(NotFillable.selector);
        take(alice, bid, id);
        bid.price = 2999e6;
        vm.expectRevert(NotFillable.selector);
        take(bob, bid, id);
        bid.price = 3000e6;
        bid.series.isCall = true;
        vm.expectRevert(NotFillable.selector);
        take(bob, bid, id);
        bid.series.isCall = false;
        bid.series.expiry += 60;
        vm.expectRevert(NotFillable.selector);
        take(bob, bid, id);
        bid.series.expiry -= 60;
        vm.prank(alice);
        npm.approve(address(0), w.tokenId);
        require(!book.executable(id));
        vm.expectRevert(InvalidSource.selector);
        take(bob, bid, id);
        vm.prank(alice);
        npm.approve(address(book), w.tokenId);
        (,,, uint128 original,,) = npm.nft(w.tokenId);
        npm.setFlags(true, false);
        vm.expectRevert(InexactFunding.selector);
        take(bob, bid, id);
        require(house.lockedQuote() == 0 && book.tradeCount() == 0 && book.order(id).remaining == 5);
        (,,, uint128 afterFailed,,) = npm.nft(w.tokenId);
        require(original == afterFailed);
        npm.setFlags(false, true);
        take(bob, bid, id);
        require(house.lockedQuote() == 160e6 && book.order(id).remaining == 3);
    }

    function testReplacedNFTAndOneLotCoverage() external {
        Request memory w = write(alice, true, 4, 100e6);
        uint128 saved = w.liquidityPerLot;
        w.liquidityPerLot -= 2;
        vm.expectRevert(InvalidSource.selector);
        post(alice, w);
        w.liquidityPerLot = saved;
        uint256 old = post(alice, w);
        vm.expectRevert(InvalidSource.selector);
        post(alice, w);
        vm.prank(alice);
        npm.transfer(chris, w.tokenId);
        require(!book.executable(old));
        vm.prank(chris);
        npm.approve(address(book), w.tokenId);
        uint256 fresh = post(chris, w);
        require(book.order(old).cancelled && book.executable(fresh));
        vm.expectRevert(InvalidSource.selector);
        post(alice, w);
        require(book.executable(fresh));
    }

    function testTermsAndPages() external {
        Request memory r = request(Side.Bid, true, 2, 1);
        vm.expectRevert(InvalidTerms.selector);
        post(bob, r);
        r.price = 10_000;
        r.series.strike -= 1;
        vm.expectRevert(InvalidTerms.selector);
        post(bob, r);
        r.series.strike += 1;
        r.series.expiry += 1;
        vm.expectRevert(InvalidTerms.selector);
        post(bob, r);
        r.series.expiry -= 1;
        uint256 bid = post(bob, r);
        take(alice, write(alice, true, 1, 10_000), bid);
        (LimitOrder[] memory list, bool[] memory live) = book.orderPage(1, 64);
        require(list.length == 1 && live[0] && list[0].remaining == 1);
        require(book.tradePage(1, 64).length == 1 && book.seriesPage(2, 1).length == 0);
        vm.expectRevert(BadPage.selector);
        book.orderPage(0, 1);
        vm.expectRevert(BadPage.selector);
        book.tradePage(1, 65);
        OptionLens.Row[] memory rows = lens.instruments(1, 10);
        require(rows.length == 1 && rows[0].key == key(true) && rows[0].issued == 1);
        bytes32[] memory ks = new bytes32[](1);
        ks[0] = rows[0].key;
        OptionLens.WalletRow[] memory wallet = lens.positions(bob, ks);
        require(wallet[0].longs == 1 && wallet[0].shorts == 0);
    }

    function testNoOutsideAssetControlAndDonationsExcluded() external {
        OptionReserve v = issue(false, 1);
        vm.expectRevert(NotAuthorized.selector);
        v.allocate(1);
        vm.expectRevert(NotAuthorized.selector);
        v.pay(dan, true);
        vm.expectRevert(NotAuthorized.selector);
        v.sell(bob, dan, 1);
        vm.expectRevert(NotAuthorized.selector);
        house.finalize(key(false), 1);
        vm.expectRevert(NotAuthorized.selector);
        book.measure(1, 1, true);
        cash.mint(address(v), 77);
        issue(false, 3);
        vm.warp(expiry);
        book.settleAndClaim(key(false), 1, bob, true);
        book.claim(key(false), alice, false);
        require(cash.balanceOf(address(v)) == 77 && house.lockedQuote() == 0);
    }

    function testBatchClaimsMixedSidesAlreadyPaidAndDuplicates() external {
        OptionReserve put = issue(false, 7);
        OptionReserve call_ = issue(true, 4);
        // Bob also writes for a third account in the same series.
        uint256 id = post(bob, write(bob, false, 3, 2000e6));
        take(chris, request(Side.Bid, false, 3, 2000e6), id);
        bytes32[] memory keys = new bytes32[](3);
        uint80[] memory rounds = new uint80[](3);
        keys[0] = key(false);
        keys[1] = key(true);
        keys[2] = keys[0];
        rounds[0] = rounds[1] = 1;
        vm.prank(bob);
        vm.expectRevert();
        book.claimAll(keys, rounds);
        require(!put.fixedPrice() && !call_.fixedPrice());
        vm.warp(expiry);
        book.settleAndClaim(keys[0], 1, bob, false);
        uint256 wallet = cash.balanceOf(bob);
        vm.prank(dan);
        vm.expectRevert(NotFillable.selector);
        book.claimAll(keys, rounds);
        vm.prank(bob);
        require(book.claimAll(keys, rounds) == 2);
        require(cash.balanceOf(bob) == wallet + 210e6 && put.longReceived(bob) == 210e6);
        require(put.shortReceived(bob) == 150e6 && call_.redeemedLong() == 4);
        vm.prank(bob);
        vm.expectRevert(NotFillable.selector);
        book.claimAll(keys, rounds);
        vm.prank(alice);
        require(book.claimAll(keys, rounds) == 2 && btc.balanceOf(alice) == 400000);
        vm.prank(chris);
        require(book.claimAll(keys, rounds) == 1);
        require(house.lockedBase() == 0 && house.lockedQuote() == 0);
    }

    function testBatchCannotPartiallySettleOrUseInvalidSize() external {
        OptionReserve put = issue(false, 5);
        bytes32[] memory keys = new bytes32[](2);
        keys[0] = key(false);
        keys[1] = key(true);
        uint80[] memory rounds = new uint80[](2);
        rounds[0] = 1;
        vm.warp(expiry);
        vm.prank(bob);
        vm.expectRevert(NotFillable.selector);
        book.claimAll(keys, rounds);
        require(!put.fixedPrice() && put.outstanding() == 400e6);
        vm.expectRevert(InvalidTerms.selector);
        book.claimAll(keys, new uint80[](1));
        vm.expectRevert(InvalidTerms.selector);
        book.claimAll(new bytes32[](0), new uint80[](0));
        vm.expectRevert(InvalidTerms.selector);
        book.claimAll(new bytes32[](17), new uint80[](17));
        book.settleAndClaim(keys[0], 1, bob, true);
        require(put.longReceived(bob) == 150e6);
    }

    function testDeterministicTestIndexGates() external {
        TestnetIndex index = new TestnetIndex();
        require(index.scenario(0) == 76_000e6 && index.scenario(3 hours) == 84_000e6);
        require(index.scenario(6 hours) == 76_000e6 && index.scenario(90 minutes) == 80_000e6);
        vm.expectRevert(TestnetIndex.InvalidObservation.selector);
        index.priceAt(expiry, 1);
        vm.warp(expiry + 1);
        vm.expectRevert(TestnetIndex.InvalidObservation.selector);
        index.priceAt(expiry, 0);
        require(index.priceAt(expiry, 1) == index.scenario(expiry));
    }
}
