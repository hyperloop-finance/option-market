// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ITermMarket} from "../interfaces/ITermMarket.sol";
import {ISeriesVault} from "../interfaces/ISeriesVault.sol";
import {PutMath} from "../libraries/PutMath.sol";

/// @notice Section 7 admission check only. A lending integration must enforce unique
/// attribution, custody and execution-loss assumptions itself. This view cannot pledge a claim.
contract LoanCoverageLens {
    struct Loan {
        address escrow;
        address underlying;
        address quote;
        address settlementRule;
        uint64 maturity;
        uint128 quantity;
        uint128 debtDue;
        uint128 lossBound;
    }

    /// @dev The caller must pin a trusted market and obtain loan inputs from its own ledger.
    function matches(ITermMarket market, uint256 id, Loan calldata loan) external view returns (bool) {
        ITermMarket.Order memory o = market.order(id);
        if (
            o.state != ITermMarket.State.Active || o.maturity <= block.timestamp || loan.escrow.code.length == 0
                || loan.debtDue == 0 || o.buyer != loan.escrow || o.quantity != loan.quantity
                || o.maturity != loan.maturity || market.underlying() != loan.underlying
                || address(market.quote()) != loan.quote || address(market.oracle()) != loan.settlementRule
        ) return false;
        ISeriesVault vault = market.vaultOf(id);
        if (
            vault.phase() != ISeriesVault.Phase.Active || vault.buyer() != loan.escrow || vault.remaining() != o.reserve
                || market.quote().balanceOf(address(vault)) < o.reserve
        ) return false;
        // Conservative qK, not the rounded-up token reserve.
        return uint256(loan.debtDue) + loan.lossBound <= uint256(o.quantity) * o.strike / PutMath.UNIT;
    }
}
