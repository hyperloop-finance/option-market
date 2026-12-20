# Hyperloop Option Market

**A proposed on-chain options market for loans, spot holdings and perpetual positions.**

[Read the research paper (PDF)](whitepaper/Hyperloop%20-%20Term%20Liquidity%20Options%20-%20Research%20v1.pdf) · [Awakening contracts](https://github.com/hyperloop-finance/awakening-contracts) · [Hyperloop Finance](https://www.hyperloop-fi.xyz/)

## Where demand comes from

- **Awakening loans** need a put matched to the collateral, loan amount and maturity.
- **On-chain collar loans** would add a call that the borrower sells to offset part of the put premium.
- **Spot and perpetual positions** could use the same market to buy puts or calls tailored to the size and duration of a hedge.

## Where liquidity could come from

Our first proposal, **Term Liquidity Options (TLO)**, lets Uniswap v3 liquidity providers commit capital to write fixed-maturity puts. The linked research paper covers this design. Other sources are exploratory.

| Potential participants | Research question |
| --- | --- |
| Uniswap v3 LPs | How can a provider move part of a position into a dedicated put reserve and earn a premium? |
| Aave suppliers | How much supplied capital could a participant withdraw and commit after accounting for outstanding debt and available liquidity? |
| Hyperliquid liquidity providers | When could a vault participant withdraw capital for option reserves, given lockups and changes in vault equity? |

Each participant would opt in. Only assets transferred into a dedicated reserve would count toward its coverage. None of these integrations is live.

## How Uniswap LP capital supplies protection

1. **Commit LP capital.** A liquidity provider authorizes a designated portion of an eligible Uniswap v3 position to be withdrawn using existing Uniswap interfaces, without modifying Uniswap contracts.
2. **Lock the protection reserve.** The withdrawn quote assets enter a segregated reserve sized to cover the put's maximum payout. The committed capital leaves active market making and cannot be withdrawn or reused during the protection term.
3. **Earn an upfront premium.** The LP becomes the put writer, receives the premium and accepts the downside risk. The protection buyer receives a fixed-maturity put claim.
4. **Settle onchain.** At maturity, the reserve pays the buyer according to the agreed settlement price, and the LP receives the residual reserve.

The construction reuses **existing LP capital and provider relationships**. The proposed payout contract and dedicated reserve convert the committed assets into fixed-maturity protection. The same capital is not simultaneously active Uniswap liquidity and fully available option collateral.

## Planned lending integration

- Match each put's underlying asset, notional, strike and maturity to the loan's protection requirements.
- Attribute option coverage to loans through Hyperloop Awakening's Put Attribution Token (PAT) layer.
- Make reserve coverage and protection terms verifiable before loan origination.
- Integrate option redemption with loan settlement.
- Complement external option venues with puts written by participating liquidity providers.

Full reserve coverage removes the need for the writer to top up margin or be liquidated to fund the specified payoff. Payment still depends on correct contracts, valid settlement prices, available reserve tokens and a functioning underlying chain. This is not an unconditional zero-loss guarantee or a claim of lower premiums or higher capital efficiency.

## Status

Research and early-stage design. This repository contains the project overview and research whitepaper. TLO contracts and Uniswap integrations are not yet implemented here.

## Related work

- [Awakening whitepaper](https://github.com/hyperloop-finance/awakening-whitepaper) covers the loan payoff and the assumptions behind option attribution.
- [Uniswap v3 documentation](https://docs.uniswap.org/contracts/v3/overview) describes the liquidity positions this proposal would use.
