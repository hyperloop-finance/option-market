"""Deployment calculations run without a wallet or an RPC."""
import unittest
from unittest.mock import patch
import exchange
import testnet as tx


class LaunchTest(unittest.TestCase):
    def test_rpc_transport_recovers_reads_but_never_replays_writes(self):
        with patch.object(tx, "url", "https://example.invalid", create=True):
            with patch.object(tx, "run", return_value='{"result":"0x01"}') as run:
                for method in ("eth_call", "eth_getTransactionReceipt", "eth_sendRawTransaction"):
                    self.assertEqual(tx.rpc(method), "0x01")
                    args = run.call_args.args
                    self.assertIn("--http1.1", args)
                    if method == "eth_sendRawTransaction":
                        self.assertNotIn("--retry-all-errors", args)
                        self.assertEqual(args[args.index("--retry") + 1], "0")
                    else:
                        self.assertIn("--retry-all-errors", args)
                        self.assertEqual(args[args.index("--retry") + 1], "2")

    def test_receiver_uses_the_combined_solidity_artifact(self):
        receiver = "0x" + "ad" * 20
        router = "0x" + "14" * 20
        source = "0x" + "fe" * 20
        with patch.object(
            exchange.Path, "read_text", autospec=True, return_value='{"bytecode":{"object":"0xcafe"}}'
        ) as read:
            with patch.object(
                exchange, "send", create=True, return_value={"contractAddress": receiver}
            ) as send:
                self.assertEqual(exchange.create("CCIPFixing", router, source), receiver)
                read.assert_called_once_with(exchange.Path("out/ChainlinkFixing.sol/CCIPFixing.json"))
                send.assert_called_once_with(
                    "CCIPFixing", None, "0xcafe" + router[2:].zfill(64) + source[2:].zfill(64)
                )

    def test_levels_straddle_observed_price_and_use_actual_strike(self):
        center, strikes = exchange.grid(49301.23)
        self.assertEqual(center, 49000)
        self.assertEqual(strikes, [43000, 45000, 47000, 48000, 49000, 50000, 51000, 53000, 55000])
        for call in [True, False]:
            row = exchange.level(center, call, 7, 0, 49301.23, center)
            strike, _, bid, ask, n = row[1:-1].split(",")
            self.assertEqual(int(strike), 49_000_000_000)
            self.assertLess(500_000_000, int(bid))
            self.assertLess(int(bid), int(ask))
            self.assertLess(int(ask), 3_000_000_000)
            self.assertEqual(n, "8")

    def test_relay_quote_preserves_full_uint80_and_rejects_bad_cost(self):
        ceiling = exchange.relay_budget
        self.assertEqual(ceiling(50001), 55002)
        for fee in (0, -1, 500_000_000_000_000):
            with self.assertRaises(RuntimeError):
                ceiling(fee)
        self.assertEqual(
            exchange.words("0x" + format(18446744073710299543, "064x")), (18446744073710299543,)
        )

    def test_native_fee_cap_checked_before_signing(self):
        with self.assertRaisesRegex(RuntimeError, "Native"):
            tx.send("relay", "0x" + "11" * 20, "0x", value=10**18)

    def test_no_seed_when_feed_is_stale_or_unsound(self):
        validate = exchange.check_index
        self.assertEqual(validate((2**64 + 7, 49_000_000_000, 4000), 4040), 49_000)
        for data in [
            (2**64 + 7, 49_000_000_000, 2500),
            (1, 0, 4000),
            (2**64 + 7, 49_000_000_000, 4041),
        ]:
            with self.assertRaises(RuntimeError):
                validate(data, 4040)


if __name__ == "__main__":
    unittest.main()
