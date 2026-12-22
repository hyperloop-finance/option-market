// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {TestnetFixing} from "../src/testnet/TestnetFixing.sol";

interface NetworkVm {
    function chainId(uint256) external;
    function expectRevert(bytes4) external;
}

contract TestnetFixingTest {
    NetworkVm constant vm = NetworkVm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function testTestnetOnly() external {
        vm.chainId(1);
        vm.expectRevert(TestnetFixing.WrongNetwork.selector);
        new TestnetFixing();
        vm.chainId(421614);
        new TestnetFixing();
        vm.chainId(46630);
        TestnetFixing source = new TestnetFixing();
        uint64 now_ = uint64(block.timestamp);
        vm.expectRevert(TestnetFixing.InvalidObservation.selector);
        source.priceAt(now_ + 1, 1);
        vm.expectRevert(TestnetFixing.InvalidObservation.selector);
        source.priceAt(now_, 2);
        require(source.priceAt(now_, 1) == 50_000e6);
    }
}
