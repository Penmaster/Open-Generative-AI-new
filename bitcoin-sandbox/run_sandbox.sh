#!/usr/bin/env bash
#
# Bitcoin validation mechanics — guided regtest experiment.
#
# Runs entirely on a private regtest chain (no real network). It shows:
#   1. coins can only be MINED into existence (not "sent from nowhere")
#   2. a valid spend confirming
#   3. the UTXO set that tracks ownership
#   4. an INVALID spend (no valid signature) being REJECTED by the node
#   5. a spend of a NON-EXISTENT output ("coins from thin air") being REJECTED
#
# Steps 4 and 5 are the whole point: you watch the network refuse exactly the
# thing the original "create coins and send them" idea was trying to do.

set -euo pipefail

# ---------------------------------------------------------------------------
# Backend detection: docker container `btc-sandbox`, or a local bitcoind.
# ---------------------------------------------------------------------------
RPC_ARGS=(-regtest -rpcuser=sandbox -rpcpassword=sandbox -rpcconnect=127.0.0.1 -rpcport=18443)
BACKEND="${BACKEND:-auto}"
LOCAL_DATADIR="$(cd "$(dirname "$0")" && pwd)/.regtest-data"
SPAWNED_LOCAL=0

bcli() { bitcoin-cli "${RPC_ARGS[@]}" "$@"; }

start_local_bitcoind() {
  command -v bitcoind >/dev/null 2>&1 || {
    echo "ERROR: no docker container 'btc-sandbox' running and 'bitcoind' not on PATH."
    echo "Either run 'docker compose up -d' first, or install Bitcoin Core."
    exit 1
  }
  mkdir -p "$LOCAL_DATADIR"
  echo ">> starting throwaway local bitcoind in $LOCAL_DATADIR"
  bitcoind -regtest -daemon -server=1 -txindex=1 \
    -datadir="$LOCAL_DATADIR" \
    -rpcuser=sandbox -rpcpassword=sandbox -rpcport=18443 -fallbackfee=0.0002 >/dev/null
  SPAWNED_LOCAL=1
  RPC_ARGS+=(-datadir="$LOCAL_DATADIR")
}

cleanup() {
  if [[ "$SPAWNED_LOCAL" == "1" ]]; then
    echo; echo ">> stopping local bitcoind"
    bitcoin-cli "${RPC_ARGS[@]}" stop >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

if [[ "$BACKEND" == "local" ]]; then
  start_local_bitcoind
elif docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^btc-sandbox$'; then
  echo ">> using docker container 'btc-sandbox'"
  bcli() { docker exec btc-sandbox bitcoin-cli "${RPC_ARGS[@]}" "$@"; }
else
  start_local_bitcoind
fi

# Wait for RPC to come up.
echo ">> waiting for node RPC..."
for _ in $(seq 1 30); do
  if bcli getblockchaininfo >/dev/null 2>&1; then break; fi
  sleep 1
done
bcli getblockchaininfo >/dev/null 2>&1 || { echo "RPC never became ready"; exit 1; }

line() { printf '\n=== %s ===\n' "$1"; }

# Load (or create) a wallet.
bcli createwallet sandbox >/dev/null 2>&1 || bcli loadwallet sandbox >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
line "STAGE 1: coins come into existence ONLY by mining (coinbase)"
# ---------------------------------------------------------------------------
MINER_ADDR=$(bcli getnewaddress "miner" bech32)
echo "Mining 101 blocks to: $MINER_ADDR"
echo "(101 because a coinbase reward needs 100 confirmations to become spendable.)"
bcli generatetoaddress 101 "$MINER_ADDR" >/dev/null
echo "Spendable balance now: $(bcli getbalance) BTC"
echo "Note: there was no 'send from nowhere'. The subsidy was created by the"
echo "coinbase transaction inside the block we mined — the only minting allowed."

# ---------------------------------------------------------------------------
line "STAGE 2: a VALID spend — sending coins you actually own"
# ---------------------------------------------------------------------------
DEST_ADDR=$(bcli getnewaddress "recipient" bech32)
echo "Sending 10 BTC to a fresh address: $DEST_ADDR"
TXID=$(bcli sendtoaddress "$DEST_ADDR" 10)
echo "Accepted into mempool. txid=$TXID"
bcli generatetoaddress 1 "$MINER_ADDR" >/dev/null
echo "Confirmed. The raw transaction (inputs = UTXOs spent, outputs = new UTXOs):"
bcli getrawtransaction "$TXID" true | sed -n '1,60p'

# ---------------------------------------------------------------------------
line "STAGE 3: the UTXO set that proves ownership"
# ---------------------------------------------------------------------------
echo "Unspent outputs the wallet can spend (each carries the script that locks it):"
bcli listunspent | sed -n '1,40p'

# ---------------------------------------------------------------------------
line "STAGE 4: INVALID spend (no valid signature) — node MUST reject"
# ---------------------------------------------------------------------------
# Take a real, spendable UTXO and build a raw tx spending it — but DON'T sign.
# This mimics "send coins from an address whose key you don't hold."
UTXO=$(bcli listunspent | python3 -c 'import sys,json;u=json.load(sys.stdin)[0];print(u["txid"],u["vout"],u["amount"])')
read -r IN_TXID IN_VOUT IN_AMT <<<"$UTXO"
OUT_AMT=$(python3 -c "print(round(${IN_AMT}-0.0001,8))")
SINK_ADDR=$(bcli getnewaddress "sink" bech32)

RAW=$(bcli createrawtransaction \
  "[{\"txid\":\"$IN_TXID\",\"vout\":$IN_VOUT}]" \
  "{\"$SINK_ADDR\":$OUT_AMT}")
echo "Built an UNSIGNED transaction spending $IN_TXID:$IN_VOUT"
echo "Broadcasting it (this is the forbidden 'spend without proving ownership')..."
if bcli sendrawtransaction "$RAW" 2>&1 | tee /tmp/_reject1.txt; then
  echo "!! Unexpected: it was accepted. (Should not happen.)"
else
  echo ">> REJECTED, as it must be. The node ran script/signature verification"
  echo "   and found no valid signature for the input being spent."
fi

# ---------------------------------------------------------------------------
line "STAGE 5: spend a NON-EXISTENT output ('coins from thin air') — REJECTED"
# ---------------------------------------------------------------------------
FAKE_TXID="0000000000000000000000000000000000000000000000000000000000000001"
RAW2=$(bcli createrawtransaction \
  "[{\"txid\":\"$FAKE_TXID\",\"vout\":0}]" \
  "{\"$SINK_ADDR\":1.0}")
echo "Built a tx whose input ($FAKE_TXID:0) does not exist in the UTXO set."
echo "Broadcasting it..."
if bcli sendrawtransaction "$RAW2" 2>&1 | tee /tmp/_reject2.txt; then
  echo "!! Unexpected: it was accepted. (Should not happen.)"
else
  echo ">> REJECTED. Error references missing inputs: there is no such UTXO to spend."
fi

line "CONCLUSION"
cat <<'EOF'
You just watched the answer to the original question, with real Bitcoin Core:

  * Coins are minted ONLY by mining (Stage 1). There is no "send from nowhere."
  * A valid spend requires owning the input UTXOs and signing for them (Stage 2-3).
  * A spend without a valid signature is REJECTED (Stage 4).
  * A spend referencing coins that don't exist is REJECTED (Stage 5).

The sender's software can construct anything it likes. The NETWORK's acceptance
rules decide what is real — and they are exactly what make "create coins on a
real address you don't control" impossible. That's a security property, not a
missing feature.
EOF
