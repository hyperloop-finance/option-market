"""Exercise public fixtures on a private Anvil fork. Never submit transactions to the upstream RPC."""
from pathlib import Path
import json
import subprocess
import time


def verify(chain, endpoint, port):
    d = json.loads((Path(__file__).resolve().parents[2]/"deployments"/f"{chain}.json").read_text())
    url = f"http://127.0.0.1:{port}"

    def cast(*args):
        return subprocess.check_output(["cast", *args, "--rpc-url", url], text=True).strip()

    node = subprocess.Popen(["anvil", "--silent", "--host", "127.0.0.1", "--port", str(port),
                             "--chain-id", "31337", "--fork-url", endpoint])
    try:
        for _ in range(60):
            time.sleep(1)
            if node.poll() is not None:
                raise RuntimeError("Anvil failed to start")
            try:
                if cast("chain-id") == "31337":
                    break
            except subprocess.CalledProcessError:
                continue
        else:
            raise RuntimeError("Expected a local 31337 fork")
        buyer = json.loads(cast("rpc", "eth_accounts"))[1]
        market = d["market"]
        cash = d["quote"]

        def send(to, *args):
            receipt = json.loads(cast("send", "--unlocked", "--from", buyer, "--gas-limit", "6000000",
                                      "--json", to, *args))
            if receipt["status"] != "0x1":
                raise RuntimeError("Fork transaction failed: " + args[0])

        def balance(token):
            return int(cast("call", token, "balanceOf(address)", buyer), 16)

        for token in d["faucet"]:
            a = token["address"]
            before = balance(a)
            send(a, "faucet()")
            assert balance(a) - before == 1000 * 10**token["decimals"]
        start = balance(cash)
        send(cash, "approve(address,uint256)", market, "30000000")
        send(market, "fill(uint256)", "1")
        assert balance(cash) == start - 30000000
        assert int(cast("call", market, "locked()"), 16) == 800000000
        cast("rpc", "evm_increaseTime", str(31*86400))
        send(market, "finalize(uint256,uint80)", "1", "1")
        send(market, "claim(uint256,bool)", "1", "true")
        send(market, "claim(uint256,bool)", "1", "false")
        assert balance(cash) == start + 270000000
        assert int(cast("call", market, "locked()"), 16) == 0
        print(chain, "3 faucet deltas, fill, fixing, both claims OK", flush=True)
    finally:
        node.terminate()
        node.wait(timeout=10)


if __name__ == "__main__":
    verify(421614, "https://sepolia-rollup.arbitrum.io/rpc", 18547)
    verify(46630, "https://rpc.testnet.chain.robinhood.com", 18548)
