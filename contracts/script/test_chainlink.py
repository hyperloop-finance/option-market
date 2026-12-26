"""Deployment calculations run without a wallet or an RPC."""
import unittest
import exchange
import testnet as tx


class LaunchTest(unittest.TestCase):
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
