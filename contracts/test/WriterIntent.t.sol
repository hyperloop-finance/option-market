// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {MarketFixture} from "./TermMarket.t.sol";
import {ITermMarket} from "../src/interfaces/ITermMarket.sol";
import {WriterIntent, IERC1271} from "../src/ratifiers/WriterIntent.sol";

contract DigestHarness {
    function digest(ITermMarket.Offer calldata o) external view returns (bytes32) {
        return WriterIntent.digest(o, address(4), address(5), address(6), address(7));
    }
}

contract WriterIntentTest is MarketFixture {
    uint256 constant key = 12345;
    bytes32 accepted;

    function isValidSignature(bytes32 hash, bytes calldata) external view returns (bytes4) {
        return hash == accepted ? IERC1271.isValidSignature.selector : bytes4(0);
    }

    function offerFor(address writer) private returns (ITermMarket.Offer memory) {
        vm.prank(writer);
        uint256 token = npm.open(100000e6);
        vm.prank(writer);
        npm.approve(address(m), token);
        return ITermMarket.Offer(writer, buyer, token, 85000e6, 1e8, 80000e6, 3000e6, t, t - 1, 42);
    }

    function signed(ITermMarket.Offer memory o) private view returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, m.hashOffer(o));
        return abi.encodePacked(r, s, v);
    }

    function testViemTypedDataVector() public {
        vm.chainId(31337);
        vm.etch(address(3_000), address(new DigestHarness()).code);
        // Fixed vector generated independently with viem.hashTypedData. Avoid precompile addresses.
        ITermMarket.Offer memory o =
            ITermMarket.Offer(address(1), address(2), 9, 85000e6, 1e8, 80000e6, 3000e6, t, t - 1, 42);
        require(
            DigestHarness(address(3_000)).digest(o)
                == 0xd0db97029780dd49b763f926b047fb10e35a1c72dcc4c114baf528b64c5801b7
        );
    }

    function testExactFillAndSignedReplay() external {
        ITermMarket.Offer memory o = offerFor(vm.addr(key));
        bytes memory signature = signed(o);
        vm.prank(buyer);
        uint256 id = m.fillSigned(o, signature);
        require(m.nonceUsed(o.writer, 42) && m.order(id).buyer == buyer && m.listingOf(o.tokenId) == 0);
        require(m.vaultOf(id).writer() == o.writer && cash.balanceOf(o.writer) == o.premium);
        vm.expectRevert(ITermMarket.NonceUnavailable.selector);
        vm.prank(buyer);
        m.fillSigned(o, signature);
    }

    function testWrongBuyerTamperAndWrongChain() external {
        ITermMarket.Offer memory o = offerFor(vm.addr(key));
        bytes memory sig = signed(o);
        vm.expectRevert(ITermMarket.Unauthorized.selector);
        m.fillSigned(o, sig);
        o.premium++;
        vm.expectRevert(ITermMarket.InvalidSignature.selector);
        vm.prank(buyer);
        m.fillSigned(o, sig);
        o.premium--;
        vm.chainId(block.chainid + 1);
        vm.expectRevert(ITermMarket.InvalidSignature.selector);
        vm.prank(buyer);
        m.fillSigned(o, sig);
        require(!m.nonceUsed(o.writer, 42) && m.count() == 0);
    }

    function testCancelledNonce() external {
        ITermMarket.Offer memory o = offerFor(vm.addr(key));
        bytes memory sig = signed(o);
        vm.prank(o.writer);
        m.invalidateNonce(42);
        vm.expectRevert(ITermMarket.NonceUnavailable.selector);
        vm.prank(buyer);
        m.fillSigned(o, sig);
    }

    function testExpiredSignatureAndFailedPremiumRollback() external {
        ITermMarket.Offer memory o = offerFor(vm.addr(key));
        bytes memory sig = signed(o);
        vm.prank(buyer);
        cash.approve(address(m), 0);
        vm.expectRevert();
        vm.prank(buyer);
        m.fillSigned(o, sig);
        require(m.count() == 0 && !m.nonceUsed(o.writer, 42) && npm.liquidity(1) == 100000e6 && m.locked() == 0);
        vm.warp(t);
        vm.expectRevert(ITermMarket.BadTerms.selector);
        vm.prank(buyer);
        m.fillSigned(o, sig);
    }

    function testContractWriterAndNonceIsolation() external {
        ITermMarket.Offer memory o = offerFor(address(this));
        vm.expectRevert(ITermMarket.InvalidSignature.selector);
        vm.prank(buyer);
        m.fillSigned(o, hex"01");
        accepted = m.hashOffer(o);
        vm.prank(buyer);
        m.fillSigned(o, hex"01");
        require(m.nonceUsed(address(this), 42) && !m.nonceUsed(buyer, 42));
    }
}
