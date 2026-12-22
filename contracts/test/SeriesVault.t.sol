// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {MarketFixture} from "./TermMarket.t.sol";
import {ITermMarket} from "../src/interfaces/ITermMarket.sol";
import {ISeriesVault} from "../src/interfaces/ISeriesVault.sol";
import {ITermSettlement} from "../src/interfaces/ITermSettlement.sol";
import {LoanCoverageLens} from "../src/periphery/LoanCoverageLens.sol";

contract SeriesVaultTest is MarketFixture {
    function testPreexistingDonationsCannotMaskShortCollection() external {
        // TermSettlement is CREATE #1. Pre-fund CREATE #2 independently of the NFT.
        address predicted = vm.computeCreateAddress(address(m), 2);
        cash.mint(predicted, 80000e6);
        uint256 id = post(80000e6);
        npm.faults(false, true, false, address(0));
        vm.expectRevert(ITermMarket.TransferMismatch.selector);
        buy(id);
        require(m.locked() == 0 && address(m.vaultOf(id)) == address(0) && npm.liquidity(1) == 100000e6);
        npm.faults(false, false, false, address(0));
        buy(id);
        require(address(m.vaultOf(id)) == predicted && cash.balanceOf(predicted) == 160000e6);
        vm.warp(t);
        m.finalize(id, 1);
        m.claim(id, true);
        m.claim(id, false);
        require(cash.balanceOf(predicted) == 80000e6 && m.locked() == 0);
    }

    function testDirectCallsDisallowed() external {
        uint256 id = post(80000e6);
        buy(id);
        ISeriesVault vault = m.vaultOf(id);
        ITermSettlement settlement = m.settlement();
        vm.warp(t);
        vm.expectRevert(ITermSettlement.OnlyMarket.selector);
        settlement.record(t, 1);
        vm.expectRevert(ISeriesVault.OnlyMarket.selector);
        vault.lock();
        vm.expectRevert(ISeriesVault.OnlyMarket.selector);
        vault.allocate();
        m.finalize(id, 1);
        vm.expectRevert(ISeriesVault.OnlyMarket.selector);
        vault.pay(true);
        require(cash.balanceOf(address(m)) == 0 && cash.balanceOf(address(vault)) == 80000e6);
    }

    function testSharedExpiryAcrossStrikesAndIndependentExpiry() external {
        uint256 a = post(80000e6);
        buy(a);
        uint256 second = npm.open(90000e6);
        npm.approve(address(m), second);
        uint256 b = m.list(second, 90000e6, 1e8, 90000e6, 3000e6, t, t - 1, buyer);
        buy(b);
        uint256 third = npm.open(80000e6);
        npm.approve(address(m), third);
        uint256 c = m.list(third, 80000e6, 1e8, 80000e6, 3000e6, t + 1, t - 1, buyer);
        buy(c);
        bytes32 key = m.instrumentId(80000e6, t);
        require(m.unsettledQuantity(key) == 1e8 && key != m.instrumentId(90000e6, t));
        vm.warp(t);
        vm.expectRevert(ITermMarket.WrongState.selector);
        m.allocate(a);
        m.finalizePrice(a, 4);
        require(m.vaultOf(a).phase() == ISeriesVault.Phase.PriceFinalized);
        require(m.vaultOf(b).phase() == ISeriesVault.Phase.PriceFinalized);
        require(m.vaultOf(c).phase() == ISeriesVault.Phase.Active);
        vm.expectRevert(ITermMarket.WrongState.selector);
        m.claim(b, true);
        vm.expectRevert(ITermSettlement.AlreadyFixed.selector);
        m.finalizePrice(b, 5);
        feed.set(10000e6);
        m.allocate(b);
        m.finalize(a, 99);
        require(m.order(a).payout == 30000e6 && m.order(b).payout == 40000e6 && m.unsettledQuantity(key) == 0);
        vm.warp(t + 1);
        m.finalize(c, 5);
        require(m.order(c).payout == 70000e6);
    }

    function testUnavailableFixingThenValidZero() external {
        uint256 id = post(80000e6);
        buy(id);
        ISeriesVault v = m.vaultOf(id);
        vm.warp(t);
        feed.pause(true);
        vm.expectRevert();
        m.finalize(id, 1);
        require(v.phase() == ISeriesVault.Phase.Active && v.remaining() == 80000e6);
        feed.pause(false);
        feed.set(0);
        m.finalize(id, 1);
        (address recipient, uint128 due, bool paid) = v.entitlement(true);
        require(recipient == buyer && due == 80000e6 && !paid);
        m.claim(id, true);
        require(v.remaining() == 0 && v.phase() == ISeriesVault.Phase.Claimable);
        m.claim(id, false);
        require(v.phase() == ISeriesVault.Phase.Closed);
    }

    function testDeficitCannotSpendAnotherSeries() external {
        uint256 a = post(80000e6);
        uint256 b = post(80000e6);
        buy(a);
        buy(b);
        require(m.unsettledQuantity(m.instrumentId(80000e6, t)) == 2e8);
        ISeriesVault va = m.vaultOf(a);
        ISeriesVault vb = m.vaultOf(b);
        require(address(va) != address(vb));
        vm.warp(t);
        m.finalize(a, 1);
        m.allocate(b);
        cash.burn(address(va), 1);
        vm.expectRevert(ISeriesVault.UnfundedReserve.selector);
        m.claim(a, true);
        m.claim(b, false);
        m.claim(b, true);
        require(m.locked() == 80000e6 && va.remaining() == 80000e6 && !m.order(a).buyerPaid);
        require(cash.balanceOf(address(vb)) == 0 && vb.phase() == ISeriesVault.Phase.Closed);
    }

    function testLoanChecksBasisCustodyAndFinalDebt() external {
        LoanCoverageLens lens = new LoanCoverageLens();
        vm.etch(buyer, hex"00");
        LoanCoverageLens.Loan memory loan =
            LoanCoverageLens.Loan(buyer, m.underlying(), address(cash), address(feed), t, 1e8, 79000e6, 1000e6);
        uint256 id = post(80000e6);
        require(!lens.matches(m, id, loan));
        buy(id);
        require(lens.matches(m, id, loan));
        loan.lossBound++;
        require(!lens.matches(m, id, loan));
        loan.lossBound--;
        loan.maturity++;
        require(!lens.matches(m, id, loan));
        loan.maturity--;
        loan.escrow = address(this);
        require(!lens.matches(m, id, loan));
        loan.escrow = buyer;
        loan.settlementRule = address(1);
        require(!lens.matches(m, id, loan));
        loan.settlementRule = address(feed);
        vm.warp(t);
        require(!lens.matches(m, id, loan));
    }

    function testFuzzFractionalReserve(uint64 units, uint64 strike, uint64 price, bool buyerFirst) external {
        if (units == 0 || strike == 0) return;
        uint128 expected = uint128((uint256(units) * strike + 99999999) / 1e8);
        uint256 token = npm.open(expected);
        npm.approve(address(m), token);
        uint256 id = m.list(token, expected, units, strike, 1, t, t - 1, buyer);
        buy(id);
        vm.warp(t);
        feed.set(price);
        m.finalize(id, 1);
        uint256 p = price >= strike ? 0 : (uint256(units) * (strike - price) + 99999999) / 1e8;
        require(m.order(id).payout == p);
        m.claim(id, buyerFirst);
        require(m.locked() == (buyerFirst ? expected - p : p));
        m.claim(id, !buyerFirst);
        require(m.locked() == 0 && cash.balanceOf(address(m.vaultOf(id))) == 0);
    }
}
