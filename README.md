# AtomForge

A synthetic asset protocol on the Stacks blockchain that provides nanotechnology sector exposure through collateralized debt positions (CDPs). Users deposit STX as collateral to mint NANO, a synthetic token pegged to the nano-sector index via an on-chain price oracle. Positions are managed with enforced collateral ratios, liquidation mechanics, and protocol fee collection.

---

## Features

- **Collateralized Debt Positions (CDPs):** Lock STX collateral to mint synthetic NANO tokens at a minimum 150% collateral ratio.
- **Oracle Integration:** Trusted oracle authority pushes price updates; stale prices (older than ~24 hours / 144 blocks) block all minting and burning operations.
- **Liquidation Engine:** Under-collateralized positions (below 130% ratio) can be liquidated by third parties who receive a 10% bonus on seized collateral.
- **SIP-010 Compatible Token:** NANO supports `transfer`, `approve`, and `transfer-from` for full composability with Stacks DeFi protocols.
- **Protocol Fees:** Configurable mint and burn fees (capped at 5% each) accumulate to a treasury address and are withdrawable by the contract owner.
- **Debt Ceiling:** Global cap on total NANO supply to limit protocol risk.
- **Emergency Pause:** Contract owner can halt all minting, burning, liquidation, and transfers instantly.

---

## Contract Architecture

### Token Details

| Property | Value |
|---|---|
| Name | AtomForge Nano Synthetic |
| Symbol | NANO |
| Decimals | 8 |
| Precision factor | 1,000,000 |

### Key Parameters

| Parameter | Value |
|---|---|
| Minimum collateral ratio | 150% |
| Liquidation threshold | 130% |
| Liquidation bonus | 10% |
| Default mint fee | 0.3% |
| Default burn fee | 0.3% |
| Maximum mint/burn fee | 5% |
| Oracle staleness limit | 144 blocks (~24 hours) |
| Default debt ceiling | 100,000 NANO |

---

## Contract Functions

### Initialization

#### `initialize`
```
(initialize (initial-price uint)) -> (response bool uint)
```
One-time setup called by the contract owner. Sets the initial oracle price and marks the contract as ready. Must be called before any CDP operations.

| Parameter | Type | Description |
|---|---|---|
| initial-price | uint | Initial NANO/STX oracle price in micro-units (8 decimal precision) |

---

### Oracle

#### `update-oracle-price`
```
(update-oracle-price (new-price uint)) -> (response bool uint)
```
Pushes a new price update. Only callable by the designated oracle authority address.

| Parameter | Type | Description |
|---|---|---|
| new-price | uint | New NANO/STX price in micro-units |

---

### CDP Operations

#### `deposit-and-mint`
```
(deposit-and-mint (collateral-stx uint) (nano-to-mint uint)) -> (response uint uint)
```
Opens a new CDP or adds to an existing one. Transfers STX from the caller into the contract as collateral and mints the requested NANO amount minus the mint fee. Enforces the minimum collateral ratio and debt ceiling.

| Parameter | Type | Description |
|---|---|---|
| collateral-stx | uint | Amount of uSTX to lock as collateral |
| nano-to-mint | uint | Gross amount of uNANO to mint (fee is deducted from this) |

Returns the net NANO amount credited to the caller.

#### `burn-and-withdraw`
```
(burn-and-withdraw (nano-to-burn uint) (stx-to-withdraw uint)) -> (response uint uint)
```
Burns NANO to reduce CDP debt and optionally withdraws freed STX collateral. The burn fee is deducted before debt reduction. If both debt and collateral reach zero, the position is closed entirely.

| Parameter | Type | Description |
|---|---|---|
| nano-to-burn | uint | Gross amount of uNANO to burn |
| stx-to-withdraw | uint | Amount of uSTX to retrieve (0 to leave in position) |

Returns the net NANO amount removed from the debt.

#### `add-collateral`
```
(add-collateral (collateral-stx uint)) -> (response bool uint)
```
Deposits additional STX collateral into an existing CDP without minting more NANO. Useful for topping up a position approaching the liquidation threshold.

| Parameter | Type | Description |
|---|---|---|
| collateral-stx | uint | Amount of uSTX to add to the existing position |

---

### Liquidation

#### `liquidate`
```
(liquidate (user principal) (nano-to-repay uint)) -> (response { nano-repaid: uint, stx-seized: uint } uint)
```
Liquidates an undercollateralized position whose ratio has fallen below 130%. The liquidator burns NANO equal to the repayment amount and receives the equivalent STX collateral value plus a 10% bonus. Callers cannot liquidate their own positions.

| Parameter | Type | Description |
|---|---|---|
| user | principal | Address of the position owner to liquidate |
| nano-to-repay | uint | Amount of uNANO the liquidator will burn (clamped to the actual debt) |

Returns the actual NANO repaid and STX seized.

---

### Token Transfers

#### `transfer`
```
(transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34)))) -> (response bool uint)
```
Transfers NANO from sender to recipient. The transaction sender must equal the `sender` parameter.

#### `approve`
```
(approve (spender principal) (amount uint)) -> (response bool uint)
```
Grants a spender permission to transfer up to `amount` NANO on the caller's behalf.

#### `transfer-from`
```
(transfer-from (amount uint) (owner principal) (recipient principal) (memo (optional (buff 34)))) -> (response bool uint)
```
Transfers NANO from `owner` to `recipient` using a pre-approved allowance. Decrements the allowance by the transferred amount.

---

### Read-Only Functions

| Function | Description |
|---|---|
| `get-name` | Returns the token name |
| `get-symbol` | Returns the token symbol |
| `get-decimals` | Returns decimal places (8) |
| `get-total-supply` | Returns total NANO in circulation |
| `get-balance (account)` | Returns NANO balance for a principal |
| `get-allowance (owner spender)` | Returns approved spend amount |
| `get-position (user)` | Returns CDP details: collateral, debt, open block |
| `get-collateral-ratio (user)` | Returns current collateral ratio in PRECISION units |
| `is-liquidatable (user)` | Returns true if the position is eligible for liquidation |
| `calc-max-mintable (collateral-stx)` | Returns max NANO mintable for a given STX amount |
| `calc-nano-to-stx (nano-amount)` | Returns STX value of a NANO amount at current price |
| `get-oracle-price` | Returns current oracle price |
| `get-oracle-last-update` | Returns block height of last oracle update |
| `get-debt-ceiling` | Returns the global NANO debt ceiling |
| `get-mint-fee` | Returns the current mint fee rate |
| `get-burn-fee` | Returns the current burn fee rate |
| `get-protocol-fees` | Returns accumulated STX and NANO protocol fees |
| `get-total-collateral-locked` | Returns total uSTX held as collateral |
| `get-oracle-authority` | Returns the oracle authority address |
| `get-treasury` | Returns the treasury address |
| `is-paused` | Returns the contract pause state |
| `is-initialized` | Returns the contract initialization state |

---

### Admin Functions

All admin functions are restricted to `CONTRACT-OWNER` (the deployer).

| Function | Parameters | Description |
|---|---|---|
| `set-paused` | `(paused bool)` | Pause or unpause the contract |
| `set-oracle-authority` | `(new-authority principal)` | Update the oracle authority address |
| `set-treasury` | `(new-treasury principal)` | Update the treasury address |
| `set-debt-ceiling` | `(new-ceiling uint)` | Update the global NANO debt ceiling |
| `set-mint-fee` | `(new-fee uint)` | Update the mint fee (max 50000 = 5%) |
| `set-burn-fee` | `(new-fee uint)` | Update the burn fee (max 50000 = 5%) |
| `withdraw-protocol-fees` | none | Transfer all accumulated fees to the treasury |

---

### Error Codes

| Code | Constant | Description |
|---|---|---|
| u100 | ERR-NOT-AUTHORIZED | Caller lacks permission |
| u101 | ERR-PAUSED | Contract is paused |
| u102 | ERR-ZERO-AMOUNT | Amount must be greater than zero |
| u103 | ERR-INSUFFICIENT-BALANCE | Insufficient NANO balance |
| u104 | ERR-INSUFFICIENT-COLLATERAL | Collateral too low for operation |
| u105 | ERR-BELOW-MIN-RATIO | Resulting ratio would be below minimum |
| u106 | ERR-POSITION-NOT-FOUND | No CDP exists for this user |
| u107 | ERR-ORACLE-STALE | Oracle price has not been updated recently |
| u108 | ERR-INVALID-PRICE | Price must be greater than zero |
| u109 | ERR-TRANSFER-FAILED | Token transfer failed |
| u110 | ERR-ALREADY-INITIALIZED | Contract already initialized |
| u111 | ERR-NOT-INITIALIZED | Contract has not been initialized |
| u112 | ERR-LIQUIDATION-NOT-ALLOWED | Position is not eligible for liquidation |
| u113 | ERR-ABOVE-DEBT-CEILING | Mint would exceed the debt ceiling |
| u114 | ERR-FEE-TOO-HIGH | Fee exceeds the allowed maximum |
| u115 | ERR-INVALID-PARAMETER | A parameter value is invalid |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for deployment scripts)
- [Stacks CLI](https://docs.hiro.so/stacks-cli) (optional, for manual deployment)

### Setup

1. Clone the repository:

```bash
git clone https://github.com/your-org/atomforge.git
cd atomforge
```

2. Install Clarinet (macOS/Linux via Homebrew):

```bash
brew install clarinet
```

Or via the installer script:

```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

3. Verify installation:

```bash
clarinet --version
```

4. Install project dependencies:

```bash
clarinet requirements
```

---

## Running Tests

```bash
clarinet test
```

To run tests with verbose output:

```bash
clarinet test --watch
```

---

## Deployment

### Local Devnet

Start a local Stacks devnet and deploy the contract:

```bash
clarinet devnet start
```

In a separate terminal, deploy and initialize:

```bash
clarinet console
```

Inside the console:

```clarity
;; Deploy is automatic in devnet; initialize with a starting price
;; Price is in micro-units: 100000000 = 1 NANO/STX
(contract-call? .atomforge initialize u100000000)
```

### Testnet

1. Configure your deployer wallet in `settings/Testnet.toml`.

2. Deploy the contract:

```bash
clarinet deployments apply --testnet
```

3. After deployment, call `initialize` with your chosen starting price:

```bash
stx call <contract-address>.atomforge initialize u100000000 \
  --network testnet \
  --private-key <deployer-private-key>
```

### Mainnet

1. Configure your deployer wallet in `settings/Mainnet.toml`.

2. Generate and review the deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

4. Initialize the contract with the production oracle price:

```bash
stx call <contract-address>.atomforge initialize <initial-price> \
  --network mainnet \
  --private-key <deployer-private-key>
```

5. Set a dedicated oracle authority and treasury address:

```bash
stx call <contract-address>.atomforge set-oracle-authority <oracle-principal> \
  --network mainnet \
  --private-key <deployer-private-key>

stx call <contract-address>.atomforge set-treasury <treasury-principal> \
  --network mainnet \
  --private-key <deployer-private-key>
```

---

## Usage Example

The following sequence demonstrates a complete CDP lifecycle.

**1. Initialize (deployer only, once):**
```clarity
(contract-call? .atomforge initialize u100000000)
```

**2. Deposit collateral and mint NANO:**
```clarity
;; Deposit 10 STX (10000000 uSTX) and mint 5 NANO (500000000 uNANO)
(contract-call? .atomforge deposit-and-mint u10000000 u500000000)
```

**3. Check position health:**
```clarity
(contract-call? .atomforge get-collateral-ratio tx-sender)
(contract-call? .atomforge is-liquidatable tx-sender)
```

**4. Add collateral to improve ratio:**
```clarity
(contract-call? .atomforge add-collateral u5000000)
```

**5. Burn NANO and withdraw STX:**
```clarity
;; Burn all NANO debt and withdraw all collateral
(contract-call? .atomforge burn-and-withdraw u500000000 u15000000)
```

---

## Security Considerations

- The contract owner key has significant control over protocol parameters. Use a multisig principal for `CONTRACT-OWNER` in production.
- The oracle authority is a single trusted address. Compromise of this key allows price manipulation. Integrate a decentralized oracle or multi-party oracle aggregator before mainnet use.
- Oracle staleness checks block operations after 144 blocks without a price update. Ensure the oracle push service has high availability and monitoring.
- Liquidation bonuses are funded from collateral. During sharp price drops, collateral may be insufficient to cover the full bonus; the protocol clamps seizure to available collateral.
- Audit the contract with a qualified Clarity security firm before deploying to mainnet with real funds.

---

## License

MIT