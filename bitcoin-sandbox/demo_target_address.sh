#!/usr/bin/env bash
#
# "Send 10 coins to bc1qqzl2l359hd74lygf39acs95dxstxhv552fczhv and see what happens."
#
# This runs the experiment honestly, on a PRIVATE regtest chain, and shows the
# real result: the mainnet owner of that address receives nothing, because a
# rule-following Bitcoin node treats regtest as a separate network with separate
# coins. There is no path from this private chain to the real address.
#
# Requires the regtest node from this folder (docker compose up -d) OR a local
# bitcoind. Reuses the same RPC settings as run_sandbox.sh.

set -euo pipefail

TARGET="bc1qqzl2l359hd74lygf39acs95dxstxhv552fczhv"
HERE="$(cd "$(dirname "$0")" && pwd)"
RPC_ARGS=(-regtest -rpcuser=sandbox -rpcpassword=sandbox -rpcconnect=127.0.0.1 -rpcport=18443)

if docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^btc-sandbox$'; then
  bcli() { docker exec btc-sandbox bitcoin-cli "${RPC_ARGS[@]}" "$@"; }
elif command -v bitcoin-cli >/dev/null 2>&1; then
  RPC_ARGS+=(-datadir="$HERE/.regtest-data")
  bcli() { bitcoin-cli "${RPC_ARGS[@]}" "$@"; }
else
  echo "Start the node first: docker compose up -d   (or install Bitcoin Core)"; exit 1
fi

bcli getblockchaininfo >/dev/null 2>&1 || { echo "Node RPC not reachable. Run run_sandbox.sh first."; exit 1; }
bcli createwallet sandbox >/dev/null 2>&1 || bcli loadwallet sandbox >/dev/null 2>&1 || true

# Ensure we have spendable coins (mined, the only legitimate source).
if (( $(bcli getbalance | cut -d. -f1) < 50 )); then
  MINER=$(bcli getnewaddress miner bech32)
  bcli generatetoaddress 101 "$MINER" >/dev/null
fi

echo "=== Attempt 1: pay the address EXACTLY as given (a mainnet address) ==="
echo "Trying: sendtoaddress $TARGET 10"
if bcli sendtoaddress "$TARGET" 10 2>&1; then
  echo "(unexpected)"
else
  echo ">> Rejected: a rule-following node will not pay a MAINNET address on"
  echo "   regtest. The address itself is network-tagged. This is rule enforcement,"
  echo "   not a bug."
fi

echo
echo "=== Attempt 2: pay the SAME 20-byte program, re-tagged for this network ==="
REG_ADDR=$(python3 "$HERE/target_address_demo.py" "$TARGET")
echo "Same witness program, regtest prefix: $REG_ADDR"
TXID=$(bcli sendtoaddress "$REG_ADDR" 10)
bcli generatetoaddress 1 "$(bcli getnewaddress)" >/dev/null
echo "Confirmed on the PRIVATE chain. txid=$TXID"
echo "Output paying that program:"
bcli getrawtransaction "$TXID" true | grep -A4 "$REG_ADDR" || true

cat <<EOF

=== What actually happened ===
You "sent 10 coins" to the exact key-hash behind $TARGET.
It confirmed -- on YOUR private regtest chain only.

The real owner of $TARGET has received nothing, and never will, because:
  * regtest coins are not mainnet coins; the chains share no history or consensus.
  * No mainnet node has ever seen, or will ever accept, this transaction.
  * To pay them on the REAL network you would need real UTXOs you own plus their
    address -- there is no "create coins" step anywhere in that path.

That is the answer to "see what happens": following Bitcoin's rules is exactly
what makes coins-from-nothing-to-a-real-address impossible. The replica works
perfectly -- and that is *why* it can't do the thing.
EOF
