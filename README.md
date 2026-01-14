# Liquidity Mining Rewards Contract

A Clarity smart contract enabling liquidity providers to earn time-weighted rewards for contributing to pools on the Stacks blockchain.

## Overview

This contract implements a fair and transparent liquidity mining system where providers deposit liquidity and earn rewards based on their contribution duration and pool multiplier rates. The contract uses block-height tracking to ensure deterministic reward calculations.

## Features

- **Time-Weighted Rewards**: Rewards accumulate based on block height and liquidity duration
- **Multi-Pool Support**: Create and manage multiple mining pools with different reward rates
- **Automatic Compounding**: Provider positions automatically include pending rewards in calculations
- **Admin Controls**: Deactivate pools to halt mining activities
- **Precision Calculation**: Fixed-point arithmetic (1,000,000x scale) prevents rounding errors

## Security Features

- Admin-only pool creation and management
- Input validation on all parameters (amount checks, block duration limits)
- Reentrancy protection through `as-contract` contexts
- Pool expiration tracking to prevent operations on inactive pools
- Debt tracking to prevent reward double-claiming

## Usage

### Initialize Mining Pool
```
(contract-call? .liquidity-rewards initialize-mining-pool 
  "Stable Pair Mining" u100 u100000)
```

### Deposit Liquidity
```
(contract-call? .liquidity-rewards deposit-liquidity u1 u1000000)
```

### Withdraw Liquidity
```
(contract-call? .liquidity-rewards withdraw-liquidity u1 u500000)
```

### Harvest Rewards
```
(contract-call? .liquidity-rewards harvest-rewards u1)
```

## Error Codes

- `u100`: Admin-only action attempted by non-admin
- `u101`: Insufficient liquidity for withdrawal
- `u102`: Mining pool does not exist
- `u103`: Amount is zero or negative
- `u104`: Pool is inactive
- `u105`: No pending rewards to claim
- `u106`: Invalid pool configuration
- `u107`: Unauthorized access attempt

## Testing

Before deploying to mainnet, test all core functions:
1. Create multiple pools with varying reward multipliers
2. Deposit and withdraw liquidity with partial withdrawals
3. Verify reward calculations across different time periods
4. Test pool deactivation and expected behavior

## Deployment Notes

- Set `CONTRACT_ADMIN` to a multisig wallet address for production
- Configure reward multipliers based on desired token inflation
- Test with testnet funds before mainnet deployment
