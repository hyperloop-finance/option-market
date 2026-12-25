"""Exercise the V2 product with each public testnet's V3 pool on a private Anvil fork.

--preview deploys a disposable book and seeds quotes against the existing pool.
The default verifies the V2 release manifest and trades the deployed book on a fork.
The only signing path in this script is an unlocked account on chain 31337.
Run from contracts/ after forge build.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import socket
import sys
from tempfile import TemporaryDirectory
import time

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "script"))
import testnet as tx

SUBMIT = "submit(((uint64,uint64,bool),uint8,uint64,uint32,uint64,uint256,uint128,address),uint256[],uint8)"


def verify(chain, port, preview):
    legacy = json.loads((ROOT.parent / "deployments" / f"{chain}.json").read_text())
    tx.url = f"http://127.0.0.1:{port}"
    node = subprocess.Popen(["anvil", "--silent", "--host", "127.0.0.1", "--port", str(port),
                             "--chain-id", "31337", "--fork-url", tx.NETWORKS[chain]])
    try:
        for _ in range(90):
            time.sleep(1)
            tx.require(node.poll() is None, "Fork failed to start")
            try:
                with socket.create_connection(("127.0.0.1",port),timeout=1):
                    pass
                if int(tx.rpc("eth_chainId"), 16) == 31337:
                    break
            except (OSError, subprocess.CalledProcessError):
                continue
        else:
            raise RuntimeError("No local chain")
        tx.require("anvil" in tx.rpc("web3_clientVersion").lower(), "Only local Anvil is supported")
        buyer = tx.rpc("eth_accounts")[1]
        tx.require(tx.digest(legacy["market"]) == legacy["runtimeSha256"], "Legacy release mismatch")
        if preview:
            with TemporaryDirectory() as td:
                print(chain, "Testing a call and put against the pinned V3 pool", flush=True)
                path = Path(td) / "deployment.json"
                path.write_text(json.dumps(dict(legacy, chainId=31337, sandbox=True)))
                subprocess.run([sys.executable, "-B", "script/exchange.py", "--local", str(path), "--preview-pair"],
                               env=dict(os.environ, MARKET_RPC=tx.url), cwd=ROOT, check=True, timeout=720)
                m = json.loads(path.with_name("exchange.json").read_text())
        else:
            m = json.loads((ROOT.parent / "deployments" / "v2" / f"{chain}.json").read_text())
            tx.require(m["chainId"] == chain and not m["sandbox"], "Wrong release")
        for module, digest in m["runtime"].items():
            tx.require(tx.digest(m[module]) == digest, "Unrecognized " + module)
        tx.require(m["manager"] == legacy["manager"], "Wrong manager")
        book, cash, btc = m["book"], m["quote"], m["underlying"]

        def send(to, signature, *args):
            tx.require(node.poll() is None and int(tx.rpc("eth_chainId"), 16) == 31337, "Local fork stopped")
            receipt = json.loads(tx.run("cast", "send", "--rpc-url", tx.url, "--unlocked",
                                        "--from", buyer, "--gas-limit", "8000000", "--timeout", "480",
                                        "--rpc-timeout", "480", "--json", to,
                                        tx.calldata(signature, *args)))
            tx.require(receipt["status"] == "0x1", "Failed local transaction " + signature)

        def balance(token):
            return int(tx.read(token, "balanceOf(address)", buyer), 16)

        def total(token):
            method = "lockedBase()" if token == btc else "lockedQuote()"
            return int(tx.read(m["clearing"], method), 16)

        for token in legacy["faucet"]:
            asset = token["address"]
            prior = balance(asset)
            send(asset, "faucet()")
            tx.require(balance(asset) - prior == 1000 * 10**token["decimals"], "Faucet mismatch")
        expiry = m["seedExpiries"][0 if preview else 1]
        now = int(tx.rpc("eth_getBlockByNumber", "latest", False)["timestamp"], 16)
        tx.require(expiry > now, "Verification requires live seeded quotes")
        cost = 0
        keys = []
        start_cash, start_base = balance(cash), balance(btc)
        base_total, cash_total = total(btc), total(cash)
        send(cash, "approve(address,uint256)", book, 30_000_000)
        for call, order in ([(True,2),(False,4)] if preview else [(True,62),(False,64)]):
            # The second seed maturity has 44 orders per expiry, with the
            # 80k center asks at 18 and 20. Refuse any other instrument.
            words = tx.read(book,"order(uint256)",order)[2:]
            data = [int(words[j:j+64],16) for j in range(0,len(words),64)]
            tx.require(data[:5] == [int(m["maker"],16),expiry,80_000_000_000,int(call),1], "Seed terms changed")
            price = data[5]
            terms = f"({expiry},80000000000,{str(call).lower()})"
            request = f"({terms},0,{price},2,{expiry},0,0,{tx.ZERO})"
            send(book, SUBMIT, request, f"[{order}]", 1)
            cost += price * 2 // 1000
            encoded = tx.run("cast","abi-encode","terms(uint64,uint64,bool)",str(expiry),"80000000000",str(call).lower())
            keys.append(tx.run("cast","keccak",encoded))
        tx.require(balance(cash) == start_cash - cost, "Wrong premiums")
        tx.require(total(btc) == base_total + 200_000 and total(cash) == cash_total + 160_000_000, "Wrong reserves")
        tx.rpc("evm_setNextBlockTimestamp",expiry)
        tx.rpc("evm_mine")
        send(book, "claimAll(bytes32[],uint80[])", "["+",".join(keys)+"]", "[1,1]")
        price = int(tx.read(m["oracle"], "scenario(uint64)", expiry), 16)
        call_due = (200_000 * max(0,price - 80_000_000_000) + price-1)//price
        put_due = (max(0,80_000_000_000-price)*2+999)//1000
        tx.require(balance(cash) == start_cash - cost + put_due, "Put receipt mismatch")
        tx.require(balance(btc) == start_base + call_due, "Call receipt mismatch")
        for key in keys:
            send(book, "claim(bytes32,address,bool)", key, m["maker"], "false")
        tx.require(total(btc) == base_total and total(cash) == cash_total, "Outstanding obligations differ")
        print(chain, "fork passed", "preview" if preview else "published", book,
              "fixing",price,"BTC atoms",call_due,"USDC atoms",put_due,flush=True)
    finally:
        node.terminate()
        try:
            node.wait(timeout=30)
        except subprocess.TimeoutExpired:
            node.kill()
            node.wait(timeout=10)


if __name__ == "__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--preview",action="store_true")
    parser.add_argument("--chain",type=int,choices=tx.NETWORKS)
    options=parser.parse_args()
    for n, network in enumerate(tx.NETWORKS):
        if not options.chain or options.chain==network:
            verify(network,18551+n,options.preview)
