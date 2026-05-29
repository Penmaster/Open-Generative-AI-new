# Bitcoin Validation Mechanics — a regtest sandbox

This is a **safe, offline learning sandbox** for understanding how Bitcoin
decides whether a transaction is valid. It answers the question:

> "What actually happens if I try to create coins from nothing and send them
> to an address?"

The honest answer is: **nothing arrives**, because every full node rejects the
transaction. This sandbox lets you *watch that rejection happen* with real
Bitcoin Core software — on a private network, with valueless coins, with zero
connection to the real Bitcoin blockchain.

---

## Why "minting coins from some address" is impossible

Bitcoin has no "create and send" operation. It only has "spend coins you can
cryptographically prove you already own." A transaction is accepted only if it
passes **three independent checks**, run by *every* node:

| Check | What it verifies |
|-------|------------------|
| **UTXO existence** | Every input must point at an Unspent Transaction Output that actually exists in the chainstate. |
| **Signature / script** | Each input must carry a signature valid against the locking script of the output it spends. No private key → no valid signature. |
| **Value conservation** | `sum(inputs) >= sum(outputs)`; the gap is the miner fee. New coins are created *only* by the coinbase transaction, capped by the block subsidy. |

Because nodes validate independently, broadcasting a forged transaction doesn't
"land" anywhere — peers drop it before it propagates. The only ways around this
are breaking the cryptography, a 51% attack, or stealing a private key. None of
those are sandbox experiments; they're attacks. That's why this sandbox uses
`regtest` (a private chain) and never touches mainnet.

---

## What `regtest` is

`regtest` (regression-test mode) is a Bitcoin Core network mode that runs a
**completely private blockchain on your own machine**:

- You are the only miner; blocks are mined instantly on command (`generatetoaddress`).
- Coins exist only on your private chain and are worth nothing.
- There is **no peer connection to mainnet, testnet, or signet**.

It's the canonical tool the Bitcoin Core developers themselves use to test
consensus rules.

---

## Running the sandbox

### Option A — Docker (recommended, nothing to install)

```bash
cd bitcoin-sandbox
docker compose up -d        # starts a bitcoind node in regtest mode
./run_sandbox.sh            # runs the full guided experiment
docker compose down -v      # tear everything down
```

### Option B — local bitcoind

If you already have Bitcoin Core installed (`bitcoind` / `bitcoin-cli` on PATH):

```bash
cd bitcoin-sandbox
BACKEND=local ./run_sandbox.sh
```

The script auto-detects: if `docker compose` is up it talks to the container,
otherwise it spawns a throwaway local `bitcoind` in `./.regtest-data`.

---

## What the experiment demonstrates

`run_sandbox.sh` walks through five stages and prints what to look for at each:

1. **Mint coins legitimately** — mine 101 blocks so the first coinbase reward
   matures, giving you a spendable balance. (This is the *only* way coins are
   created — by mining, not by "sending from nowhere.")
2. **Send a valid transaction** — pay coins to a fresh address and watch it
   confirm. Inspect the raw transaction to see inputs (UTXOs being spent) and
   outputs.
3. **Inspect the UTXO set** — see exactly which outputs are spendable and how
   the chain tracks ownership.
4. **Attempt an invalid send** — hand-build a transaction that spends an input
   without a valid signature (i.e. "coins from an address you don't control")
   and broadcast it. **The node rejects it** with a specific error
   (`mandatory-script-verify-flag-failed` / `bad-txns-in-belowout`, etc.).
   This is the exact moment that answers the original question.
5. **Attempt to spend a non-existent UTXO** — reference an input that isn't in
   the UTXO set ("create coins from thin air") and watch `missing-inputs`.

The takeaway you can verify with your own eyes: the network's acceptance rules,
not the sender's software, decide what is real. Constructing an "invalid" send
is trivial; getting anyone to *accept* it is impossible.

---

## "But I want to pay *that specific address* and see what happens"

Run `./demo_target_address.sh`. It takes a real mainnet address and:

1. Tries to pay it directly on regtest — and shows a rule-following node
   **refuses**, because the address is tagged to the *mainnet* network.
2. Re-tags the *same* 20-byte witness program for this network and pays 10 coins
   to it — which **confirms on your private chain**.

Then it spells out the result: the real owner of that mainnet address has
received nothing and never will, because regtest coins are not mainnet coins and
no mainnet node has seen (or would accept) the transaction. This is the cleanest
possible demonstration that "following all the rules of Bitcoin" is *exactly*
what makes "create coins and land them on a real address you don't control"
impossible — the replica works perfectly, and that is precisely why it can't do
the thing.

## Files

- `docker-compose.yml` — a regtest `bitcoind` container.
- `bitcoin.conf` — regtest config (RPC creds, ports) used by the container.
- `run_sandbox.sh` — the guided experiment.
- `demo_target_address.sh` — pay a specific address on the private chain and see
  why the real owner gets nothing.
- `target_address_demo.py` — bech32 helper used by the demo above.

Everything here is disposable. Deleting `bitcoin-sandbox/.regtest-data` and
running `docker compose down -v` removes all state.
