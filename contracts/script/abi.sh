#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
  --check|--write) ;;
  *) echo "Use --check or --write" >&2; exit 2 ;;
esac
for contract in TermMarket SeriesVault TermSettlement RoundFixing LoanCoverageLens OptionBook OptionLens OptionReserve ClearingHouse ChainlinkFixing CCIPFixing TestnetIndex ScenarioMaker; do
  path="abi/$contract.json"
  if [[ "$1" == --check ]]; then
    forge inspect "$contract" abi --json | cmp - "$path"
  else
    mkdir -p abi
    json=$(forge inspect "$contract" abi --json)
    printf '%s\n' "$json" >"$path"
  fi
done
