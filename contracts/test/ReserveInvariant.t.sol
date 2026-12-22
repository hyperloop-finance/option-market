// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ITermMarket} from "../src/interfaces/ITermMarket.sol";
import {ISeriesVault} from "../src/interfaces/ISeriesVault.sol";
import {TestFixing, TestPositions} from "./Fixtures.sol";
import {MarketFixture, Vm} from "./TermMarket.t.sol";

/// @dev Exercise interleaved fills, cached expiries and claims. Only 3 public actions
/// are targeted. Every action preconditions its inputs so any revert fails the run.
contract LifecycleHandler {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    ITermMarket private immutable market;
    TestPositions private immutable npm;
    TestFixing private immutable feed;
    address private immutable buyer;

    constructor(ITermMarket m, TestPositions positions, TestFixing source, address user) {
        market = m;
        npm = positions;
        feed = source;
        buyer = user;
    }

    function issue(uint64 size, uint64 price, uint8 period) external {
        if (market.count() >= 12) return;
        uint128 quantity = uint128(size % 2e8) + 1;
        uint128 strike = uint128(price % 150000e6) + 1;
        uint128 reserve = market.cost(quantity, strike);
        uint256 token = npm.open(reserve);
        npm.approve(address(market), token);
        uint64 expiry = uint64(block.timestamp) + 2 + period % 3;
        uint256 id = market.list(token, reserve, quantity, strike, 1, expiry, uint64(block.timestamp) + 1, buyer);
        vm.prank(buyer);
        market.fill(id);
    }

    function advanceAndAllocate(uint8 index, uint64 price, bool split) external {
        if (market.count() == 0) return;
        uint256 id = 1 + index % market.count();
        ITermMarket.Order memory o = market.order(id);
        if (o.state != ITermMarket.State.Active) return;
        if (block.timestamp < o.maturity) vm.warp(o.maturity);
        feed.set(price % 170000e6);
        (bool known,,) = market.settlement().observation(o.maturity);
        if (known) market.allocate(id);
        else if (split) market.finalizePrice(id, 1);
        else market.finalize(id, 1);
    }

    function collect(uint8 index, bool side) external {
        if (market.count() == 0) return;
        uint256 id = 1 + index % market.count();
        ITermMarket.Order memory o = market.order(id);
        if (o.state == ITermMarket.State.Claimable && !(side ? o.buyerPaid : o.writerPaid)) market.claim(id, side);
    }
}

contract ReserveInvariantTest is MarketFixture {
    address[] private targets;

    function setUp() public override {
        super.setUp();
        targets.push(address(new LifecycleHandler(m, npm, feed, buyer)));
    }

    function targetContracts() external view returns (address[] memory) {
        return targets;
    }

    function invariantOutstandingCashEqualsEveryUnpaidClaim() public view {
        uint256 due;
        uint256 premiums;
        uint256 received;
        uint256 residual;
        for (uint256 id = 1; id <= m.count(); ++id) {
            ITermMarket.Order memory o = m.order(id);
            ISeriesVault vault = m.vaultOf(id);
            uint256 left = o.reserve;
            premiums += o.premium;
            require(vault.writer() == targets[0] && vault.buyer() == buyer);
            if (o.state != ITermMarket.State.Active) {
                (bool recorded,, uint128 price) = m.settlement().observation(o.maturity);
                require(recorded && price == o.fixing);
                uint256 payoff = price >= o.strike ? 0 : (uint256(o.quantity) * (o.strike - price) + 99999999) / 1e8;
                require(o.payout == payoff);
                if (o.buyerPaid) {
                    left -= payoff;
                    received += payoff;
                }
                if (o.writerPaid) {
                    left -= o.reserve - payoff;
                    residual += o.reserve - payoff;
                }
                require((o.state == ITermMarket.State.Closed) == (o.writerPaid && o.buyerPaid));
            }
            require(left == vault.remaining() && left == cash.balanceOf(address(vault)));
            due += left;
        }
        require(cash.balanceOf(address(m)) == 0 && due == m.locked());
        require(cash.balanceOf(buyer) == 10000e6 + received - premiums);
        require(cash.balanceOf(targets[0]) == residual + premiums);
    }
}
