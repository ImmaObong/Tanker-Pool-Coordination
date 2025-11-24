# Shared Tanker Logistics Smart Contract

A Clarity smart contract that enables multiple independent petrol stations to coordinate and share the cost of full fuel tanker deliveries through a pooling mechanism.

## Overview

This contract manages the complete lifecycle of shared tanker deliveries, from pool creation through payment release. It allows petrol stations to collaborate on bulk fuel purchases, reducing individual costs while ensuring fair distribution and secure payment handling.

## Features

- **Pool Creation**: Anyone can create a new tanker pool with specified capacity
- **Flexible Participation**: Stations can join pools and request specific fuel amounts
- **Secure Locking**: Logistics providers can lock pools and set delivery costs
- **Proportional Payment**: Automatic calculation of cost shares based on requested amounts
- **Escrow System**: Funds held in contract until delivery confirmation
- **Atomic Payment Release**: Automatic payment to provider when all participants confirm delivery

## Pool Lifecycle

```
┌──────────┐     ┌────────┐     ┌────────┐     ┌───────────┐     ┌──────┐
│   Open   │────▶│ Locked │────▶│ Funded │────▶│ Delivered │────▶│ Paid │
└──────────┘     └────────┘     └────────┘     └───────────┘     └──────┘
    │                │               │                │               │
    │ Stations       │ Provider      │ Stations       │ Stations      │ Auto
    │ join           │ sets cost     │ fund shares    │ confirm       │ release
```

## Contract Functions

### Public Functions

#### `create-pool`
Creates a new open tanker pool.

**Parameters:**
- `tanker-capacity-liters` (uint): Total capacity of the tanker in liters

**Returns:** `(response uint uint)` - The new pool ID on success

**Usage:**
```clarity
(contract-call? .shared-tanker-logistics create-pool u50000)
```

---

#### `join-pool`
Allows a station to join an open pool with a fuel request.

**Parameters:**
- `pool-id` (uint): ID of the pool to join
- `amount-liters` (uint): Amount of fuel requested in liters

**Returns:** `(response bool uint)`

**Requirements:**
- Pool must be in "Open" status
- Participant must not already be in any pool
- Requested amount must not exceed remaining capacity

**Usage:**
```clarity
(contract-call? .shared-tanker-logistics join-pool u0 u10000)
```

---

#### `lock-pool-and-set-cost`
Locks a pool and sets the total delivery cost. Called by logistics provider.

**Parameters:**
- `pool-id` (uint): ID of the pool to lock
- `cost` (uint): Total delivery cost in microSTX

**Returns:** `(response bool uint)`

**Requirements:**
- Pool must be in "Open" status
- Pool must have at least one participant

**Usage:**
```clarity
(contract-call? .shared-tanker-logistics lock-pool-and-set-cost u0 u1000000)
```

---

#### `fund-share`
Allows a participant to fund their proportional share of the delivery cost.

**Parameters:**
- `pool-id` (uint): ID of the pool

**Returns:** `(response bool uint)`

**Requirements:**
- Pool must be in "Locked" status
- Caller must be a participant in the pool
- Participant must not have already funded

**Cost Calculation:**
```
participant_cost = (total_cost × participant_liters) ÷ total_committed_liters
```

**Usage:**
```clarity
(contract-call? .shared-tanker-logistics fund-share u0)
```

---

#### `confirm-delivery`
Allows a participant to confirm receipt of their fuel delivery.

**Parameters:**
- `pool-id` (uint): ID of the pool

**Returns:** `(response bool uint)`

**Requirements:**
- Pool must be in "Funded" status
- Caller must be a participant in the pool
- Participant must not have already confirmed

**Usage:**
```clarity
(contract-call? .shared-tanker-logistics confirm-delivery u0)
```

---

### Read-Only Functions

#### `get-pool-details`
Retrieves complete information about a pool.

**Parameters:**
- `pool-id` (uint): ID of the pool

**Returns:** `(optional pool-data)`

**Usage:**
```clarity
(contract-call? .shared-tanker-logistics get-pool-details u0)
```

---

#### `get-participant-info`
Retrieves participant information for a specific address.

**Parameters:**
- `participant` (principal): Address of the participant

**Returns:** `(optional participant-data)`

**Usage:**
```clarity
(contract-call? .shared-tanker-logistics get-participant-info 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM)
```

---

#### `get-pool-participants`
Retrieves the list of all participants in a pool.

**Parameters:**
- `pool-id` (uint): ID of the pool

**Returns:** `(optional (list 100 principal))`

**Usage:**
```clarity
(contract-call? .shared-tanker-logistics get-pool-participants u0)
```

## Data Structures

### Pool Structure
```clarity
{
  status: (string-ascii 16),              ; Current pool status
  logistics-provider: (optional principal), ; Provider address
  total-cost: uint,                        ; Total delivery cost
  total-liters-capacity: uint,             ; Tanker capacity
  current-liters-committed: uint,          ; Total liters requested
  num-participants: uint,                  ; Number of stations
  num-funded: uint,                        ; Number who have funded
  num-confirmed: uint                      ; Number who confirmed delivery
}
```

### Participant Structure
```clarity
{
  pool-id: uint,                ; Associated pool ID
  amount-liters: uint,          ; Requested fuel amount
  funded: bool,                 ; Payment status
  confirmed-delivery: bool      ; Delivery confirmation status
}
```

## Pool Status Values

| Status | Description |
|--------|-------------|
| `Open` | Pool is accepting new participants |
| `Locked` | Pool is locked; cost is set; awaiting funding |
| `Funded` | All participants have funded their shares |
| `Delivered` | (Reserved for future use) |
| `Paid` | Provider has been paid; pool is complete |

## Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| u100 | `ERR_UNAUTHORIZED` | Caller lacks required permissions |
| u101 | `ERR_POOL_NOT_FOUND` | Pool ID does not exist |
| u102 | `ERR_ALREADY_IN_POOL` | Participant already in a pool |
| u103 | `ERR_POOL_LOCKED` | Pool is locked (not open) |
| u104 | `ERR_NOT_IN_POOL` | Caller is not a pool participant |
| u105 | `ERR_POOL_NOT_LOCKED` | Pool must be locked for this action |
| u106 | `ERR_INSUFFICIENT_CAPACITY` | Not enough capacity remaining |
| u107 | `ERR_DELIVERY_ALREADY_CONFIRMED` | Participant already confirmed |
| u108 | `ERR_NOT_LOGISTICS_PROVIDER` | No logistics provider assigned |
| u109 | `ERR_PAYMENT_NOT_READY` | Payment conditions not met |
| u110 | `ERR_INVALID_POOL_STATUS` | Pool in wrong status for action |
| u111 | `ERR_ALREADY_FUNDED` | Participant already funded share |
| u112 | `ERR_TRANSFER_FAILED` | STX transfer failed |

## Example Workflow

### 1. Create a Pool
```clarity
;; Alice creates a pool for a 50,000-liter tanker
(contract-call? .shared-tanker-logistics create-pool u50000)
;; Returns: (ok u0)
```

### 2. Stations Join
```clarity
;; Station A requests 15,000 liters
(contract-call? .shared-tanker-logistics join-pool u0 u15000)

;; Station B requests 20,000 liters
(contract-call? .shared-tanker-logistics join-pool u0 u20000)

;; Station C requests 15,000 liters
(contract-call? .shared-tanker-logistics join-pool u0 u15000)
```

### 3. Logistics Provider Locks Pool
```clarity
;; Provider locks pool and sets cost to 1,000,000 microSTX (1 STX)
(contract-call? .shared-tanker-logistics lock-pool-and-set-cost u0 u1000000)
```

### 4. Participants Fund Shares
```clarity
;; Station A funds: (1,000,000 × 15,000) ÷ 50,000 = 300,000 microSTX
(contract-call? .shared-tanker-logistics fund-share u0)

;; Station B funds: (1,000,000 × 20,000) ÷ 50,000 = 400,000 microSTX
(contract-call? .shared-tanker-logistics fund-share u0)

;; Station C funds: (1,000,000 × 15,000) ÷ 50,000 = 300,000 microSTX
(contract-call? .shared-tanker-logistics fund-share u0)
;; Pool automatically transitions to "Funded" status
```

### 5. Confirm Deliveries
```clarity
;; Each station confirms receipt
(contract-call? .shared-tanker-logistics confirm-delivery u0)
;; After last confirmation, provider automatically receives 1,000,000 microSTX
```

## Security Features

- **Escrow Protection**: Funds held in contract until all confirmations received
- **Single Pool Participation**: Participants can only join one pool at a time
- **Capacity Validation**: Prevents over-subscription of tanker capacity
- **Status Enforcement**: Each action requires specific pool status
- **Proportional Payments**: Fair cost distribution based on requested amounts
- **Atomic Payment Release**: Provider paid only when all participants confirm

## Limitations

- Maximum 100 participants per pool
- Participants can only be in one pool at a time
- No refund mechanism if delivery fails
- No partial delivery support
- Pool capacity must be set at creation

## Development

### Prerequisites
- Clarinet 0.31.1 or compatible version
- Stacks blockchain development environment

### Testing
```bash
# Check contract syntax and types
clarinet check

# Run test suite
clarinet test

# Deploy to testnet
clarinet deploy --testnet
```

### Integration Testing
```bash
# Start local Clarinet console
clarinet console

# Test pool creation
(contract-call? .shared-tanker-logistics create-pool u50000)
```

## Events

The contract emits print events for the following actions:
- `create-pool`: Pool creation
- `join-pool`: Participant joins
- `lock-pool`: Pool locked by provider
- `fund-share`: Participant funds share
- `confirm-delivery`: Delivery confirmed
- `pool-fully-funded`: All participants funded
- `release-payment`: Payment released to provider

## Future Enhancements

Potential improvements for future versions:
- Multi-signature provider approval
- Dispute resolution mechanism
- Partial delivery support
- Refund functionality
- Time-based pool expiration
- Dynamic pricing models
- Multiple pool participation
- Reputation system for providers

## License

MIT License - See LICENSE file for details

## Contributing

Contributions are welcome! Please ensure:
- Code passes `clarinet check` without errors
- All tests pass
- Follow existing code style and documentation patterns
- Include tests for new features

## Support

For issues, questions, or contributions, please open an issue in the project repository.