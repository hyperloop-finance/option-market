# Hyperloop Option Market

**Term Liquidity Options (TLO) · A local BTC / USDC put market funded by Uniswap v3 positions.**

[Read the research paper (PDF)](whitepaper/Hyperloop%20-%20Term%20Liquidity%20Options%20-%20Research%20v1.pdf) · [Awakening contracts](https://github.com/hyperloop-finance/awakening-contracts) · [Hyperloop Finance](https://www.hyperloop-fi.xyz/)

## Contracts

The public [Foundry project](contracts/) lives alongside the whitepaper. See the [contract guide](contracts/README.md) for settlement rules, assumptions and risks. To run the contract checks with Foundry 1.7.1, Python 3 and npm, start at the repository root.

```sh
cd contracts
forge fmt --check
forge test -vv
python3 integration/uniswap.py
```

## Local release · 2026-12-21

This release implements the Uniswap v3 design in the paper. It includes writer-authorized listings, atomic liquidity withdrawal and premium transfer, a dedicated vault per fill, fixed-maturity settlement and separate buyer and writer claims. Each offer fills once in full. The market accepts single-sided quote principal. Moving capital out of a position ends its participation in the pool until the owner independently redeposits it.

The market deploys a shared settlement contract and creates an immutable vault for each fill. All strikes at a given maturity share the recorded price. Public listings remain available in the app. The [contract API](contracts/src/interfaces/ITermMarket.sol) also accepts a private signed quote from a writer. The [loan coverage lens](contracts/src/periphery/LoanCoverageLens.sol) checks matching terms but does not assign a put to a loan.

| Local directory | Repository | Verified revision |
| --- | --- | --- |
| [`contracts/`](contracts/) | Public · this repository | [Same revision as this checkout](contracts/README.md) |
| `backend/` | Private | [`a3c0b4e5240733c55b6b3358946a6e8e736e91de`](https://github.com/hyperloop-finance/option-market-backend/commit/a3c0b4e5240733c55b6b3358946a6e8e736e91de) |
| `frontend/` | Private | [`fc07e73745a1a28731385802392705cf02bcd450`](https://github.com/hyperloop-finance/option-market-frontend/commit/fc07e73745a1a28731385802392705cf02bcd450) |

The frontend and backend are independent private checkouts. This repository includes the contracts and research. Access to both private repositories is required for the full app. From a fresh clone of this repository with Foundry 1.7.1, Java 21, Node 22+, pnpm 9.14.4, npm, curl and Python 3 installed, run the following commands.

```sh
git clone https://github.com/hyperloop-finance/option-market-backend.git backend
git -C backend checkout --detach a3c0b4e5240733c55b6b3358946a6e8e736e91de
git clone https://github.com/hyperloop-finance/option-market-frontend.git frontend
git -C frontend checkout --detach fc07e73745a1a28731385802392705cf02bcd450
./backend/ops/local.sh
```

With both private checkouts already present, run only the final command. Open [the local market](http://127.0.0.1:3187). Choose Writer and inspect NFT 9 to offer a put, then switch to Buyer and select Buy put in the market table to review the payoff and purchase it. Under Settlement, example #7 shows a 1 BTC put with an 80,000 strike, a 3,000 premium and a 50,000 fixing. The buyer receives 30,000 USDC and the writer reclaims 50,000 USDC. The premium was paid at fill.

The stack runs official v3 factory, pool and NFT manager bytecode on a disposable Anvil chain. Tokens, accounts and the fixed 50,000 price are local fixtures. Ctrl+C discards the chain. No public deployment or audit has taken place. The direct-feed adapter can leave reserves locked if suitable rounds are unavailable. Loan attribution, Aave, perps and other products remain research topics.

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

## Related work

- [Awakening whitepaper](https://github.com/hyperloop-finance/awakening-whitepaper) covers the loan payoff and the assumptions behind option attribution.
- [Uniswap v3 documentation](https://docs.uniswap.org/contracts/v3/overview) describes the liquidity positions this proposal would use.
