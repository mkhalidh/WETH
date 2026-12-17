# WETH — Wrapped Ether

A wrapper contract that **mints 1 WETH for every 1 ETH deposited**, and lets users **unwrap all or part of their balance** by **burning WETH** and getting **the same amount of ETH** back.

File: [`WETH.sol`](WETH.sol) — Solidity `^0.8.20`, built on **OpenZeppelin Contracts `5.4.0`** (`ERC20` + `ReentrancyGuard`).

## 1. Why Wrap ETH?

ETH is the native coin of Ethereum, so it does **not** follow the ERC-20 token standard (no `transfer`, `approve`, `transferFrom`). Many DeFi apps (DEXs, lending, NFT marketplaces) only work with ERC-20 tokens.

WETH solves this: it is an ERC-20 token that is always worth exactly 1 ETH, because every WETH is backed by 1 ETH locked inside the contract.

## 2. Why OpenZeppelin?

Instead of hand-writing the ERC-20 logic and the reentrancy lock, the contract inherits two audited, widely used OpenZeppelin contracts:

| Library contract | What it gives us |
|---|---|
| `ERC20` | Token metadata, balances, allowances, `totalSupply`, `transfer` / `approve` / `transferFrom`, and the internal `_mint` / `_burn` helpers with their standard events and errors. |
| `ReentrancyGuard` | The `nonReentrant` modifier that blocks a function from being called again before it finishes. |

The custom code is now only the WETH-specific part: **wrap, unwrap, and the backing check**.

## 3. Inherited vs Custom Functions

### Inherited from OpenZeppelin `ERC20`

| Function | Type | Purpose |
|---|---|---|
| `name()` | view | Returns `"Wrapped Ether"` |
| `symbol()` | view | Returns `"WETH"` |
| `decimals()` | view | Returns `18`, same as ETH |
| `totalSupply()` | view | Total WETH in circulation |
| `balanceOf(account)` | view | WETH held by an address |
| `allowance(owner, spender)` | view | How much `spender` may move for `owner` |
| `transfer(to, amount)` | write | Send your WETH |
| `approve(spender, amount)` | write | Allow another address to spend your WETH |
| `transferFrom(from, to, amount)` | write | Spender moves approved WETH |
| `_mint(to, amount)` | internal | Creates WETH, emits `Transfer(0x0, to, amount)` |
| `_burn(from, amount)` | internal | Destroys WETH, emits `Transfer(from, 0x0, amount)` |

Events `Transfer` and `Approval`, and errors such as `ERC20InsufficientBalance`, `ERC20InsufficientAllowance` and `ERC20InvalidReceiver`, also come from OpenZeppelin.

### Inherited from OpenZeppelin `ReentrancyGuard`

| Item | Purpose |
|---|---|
| `nonReentrant` modifier | Locks the function while it runs; any re-entry reverts with `ReentrancyGuardReentrantCall()`. |

### Custom (written in this contract)

| Item | Purpose |
|---|---|
| `constructor()` | Sets token name `"Wrapped Ether"` and symbol `"WETH"` |
| `receive()` | Wraps ETH sent directly to the contract |
| `deposit()` | Wraps ETH: mints WETH 1:1 |
| `withdraw(amount)` | Unwraps: burns WETH, then sends the same ETH back (partial allowed) |
| `isFullyBacked()` | Checks `address(this).balance >= totalSupply()` |
| `_deposit()` | Private shared mint logic used by `deposit()` and `receive()` |
| `Deposit`, `Withdrawal` events | Track wraps and unwraps |
| `ZeroAmount`, `InsufficientBalance`, `EthTransferFailed` errors | Clear revert reasons |

There is **no owner**, no admin function, and no way to mint WETH without sending ETH.

## 4. The Backing Rule

> **The amount of WETH minted must always be backed by the same amount of ETH inside the contract.**

```
address(this).balance >= totalSupply()
```

- ETH can only **enter** through `deposit()` / `receive()`, and each one **mints exactly `msg.value`**.
- ETH can only **leave** through `withdraw()`, and it **burns exactly the amount sent out**.
- `_mint` and `_burn` are `internal` in OpenZeppelin, so outside callers cannot use them. This contract calls them only from `_deposit()` and `withdraw()`.
- If the ETH transfer in `withdraw()` fails, the whole call **reverts**, so the burn is undone too.

(The balance can only ever be *higher* than the supply, e.g. if someone force-sends ETH with `selfdestruct`. It can never be lower.)

## 5. Code Walkthrough

### 5.1 Imports and inheritance

```solidity
import {ERC20} from "@openzeppelin/contracts@5.4.0/token/ERC20/ERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts@5.4.0/utils/ReentrancyGuard.sol";

contract WETH is ERC20, ReentrancyGuard {
```

- The `@5.4.0` in the path pins the exact OpenZeppelin version. Remix downloads it automatically from npm.
- Named imports (`{ERC20}`) bring in only what is needed.
- `is ERC20, ReentrancyGuard` makes WETH a full ERC-20 token with a reentrancy lock.

### 5.2 Events and errors

```solidity
event Deposit(address indexed account, uint256 amount);
event Withdrawal(address indexed account, uint256 amount);

error ZeroAmount();
error InsufficientBalance(uint256 available, uint256 required);
error EthTransferFailed();
```

- `Deposit` / `Withdrawal` let wallets, explorers and apps track wraps and unwraps. (`Transfer` from OpenZeppelin is also emitted on every mint and burn.)
- Custom errors are cheaper than revert strings and show the exact numbers when a withdraw is too large.

### 5.3 Constructor

```solidity
constructor() ERC20("Wrapped Ether", "WETH") {}
```

Passes the name and symbol to OpenZeppelin's `ERC20` constructor. `decimals()` is `18` by default, matching ETH, so `1 WETH = 10^18` units = `1 ETH = 10^18 wei`.

### 5.4 Wrapping: `receive()`, `deposit()` and `_deposit()`

```solidity
receive() external payable nonReentrant {
    _deposit();
}

function deposit() external payable nonReentrant {
    _deposit();
}

function _deposit() private {
    if (msg.value == 0) revert ZeroAmount();
    _mint(msg.sender, msg.value);
    emit Deposit(msg.sender, msg.value);
}
```

- `payable` lets the function receive ETH. The ETH (`msg.value`) is already in the contract when the code runs.
- `deposit()` is the normal way to wrap. `receive()` runs when someone sends plain ETH without calling a function, so that ETH is wrapped too instead of getting stuck.
- **No nested modifier conflict:** `nonReentrant` sits only on the two **external** entry points. The shared logic lives in the **private** `_deposit()`, which has no modifier. So the lock is taken once per call and never twice. (If `deposit()` called another `nonReentrant` function, the second lock check would revert.)
- `_mint(msg.sender, msg.value)` creates exactly as much WETH as ETH arrived.

### 5.5 Unwrapping: `withdraw(amount)`

```solidity
function withdraw(uint256 amount) external nonReentrant {
    // Checks
    if (amount == 0) revert ZeroAmount();
    uint256 balance = balanceOf(msg.sender);
    if (balance < amount) revert InsufficientBalance(balance, amount);

    // Effects
    _burn(msg.sender, amount);

    // Interaction
    (bool ok, ) = payable(msg.sender).call{value: amount}("");
    if (!ok) revert EthTransferFailed();

    emit Withdrawal(msg.sender, amount);
}
```

It follows **Checks → Effects → Interactions**:

1. **Checks** — reject `0`; reject amounts larger than the caller's WETH balance. Any amount up to the balance is fine, so **part** of the balance can be unwrapped.
2. **Effects** — `_burn` destroys the WETH **first**, lowering the balance and `totalSupply()`.
3. **Interaction** — only then is ETH sent with a low-level `.call`. `.call` is used instead of `.transfer()` because `.transfer()` forwards only 2300 gas and can fail for smart-contract wallets.
4. If the ETH send fails, `EthTransferFailed()` reverts everything, including the burn.

**Reentrancy protection, two layers:**

- Burn before send: a re-entering call would already see the lower balance.
- `nonReentrant`: any attempt to call `withdraw()`, `deposit()` or `receive()` again from inside the ETH transfer reverts immediately, which also reverts the outer call.

### 5.6 Backing check

```solidity
function isFullyBacked() external view returns (bool) {
    return address(this).balance >= totalSupply();
}
```

A free `view` function anyone can call to confirm every WETH is covered by ETH.

## 6. Test in Remix, Step by Step

1. Open [Remix IDE](https://remix.ethereum.org) and create a file `WETH.sol`. Paste the code from this repo.
2. Go to **Solidity Compiler**, choose version `0.8.20` or newer, and click **Compile WETH.sol**. Remix fetches OpenZeppelin `5.4.0` automatically from the import paths.
3. Go to **Deploy & Run Transactions**. Pick **Remix VM** (or *Injected Provider – MetaMask* for Sepolia). Select `WETH` and click **Deploy** (no constructor arguments).
4. **Check metadata** — click `name` → `Wrapped Ether`, `symbol` → `WETH`, `decimals` → `18`.
5. **Wrap with `deposit`** — set **Value** to `1` and unit to `Ether`, then click `deposit`.
   - `balanceOf(<your address>)` → `1000000000000000000`
   - `totalSupply` → `1000000000000000000`
   - `isFullyBacked` → `true`
   - In the console, open the transaction logs: `Transfer` (from `0x0`) and `Deposit`.
6. **Wrap with `receive`** — set **Value** to `1 Ether`, leave the **CALLDATA** box under *Low level interactions* empty and click **Transact**. Your balance becomes `2 WETH`.
7. **Partial unwrap** — set **Value** back to `0`. Call `withdraw` with `500000000000000000` (0.5 ETH).
   - `balanceOf` → `1.5 WETH`, your account gets `0.5 ETH` back
   - `totalSupply` → `1.5 WETH`, `isFullyBacked` → `true`
   - Logs: `Transfer` (to `0x0`) and `Withdrawal`.
8. **Error cases**
   - `withdraw(0)` → reverts with `ZeroAmount`.
   - `withdraw` more than your balance → reverts with `InsufficientBalance`.
   - `deposit` with Value `0` → reverts with `ZeroAmount`.
9. **ERC-20 transfer** — `transfer(<second account>, 500000000000000000)`, switch to the second account, and call `withdraw(500000000000000000)`: the new holder can unwrap it.
10. **Approve and transferFrom** — from account 1 call `approve(<account 2>, 100000000000000000)`, switch to account 2 and call `transferFrom(<account 1>, <account 2>, 100000000000000000)`.

## 7. Tested Scenarios

Compiled and tested with Foundry against OpenZeppelin `5.4.0`, all passing:

- Depositing mints WETH 1:1, through `deposit()` and plain ETH transfers.
- Partial withdraw burns the right amount and returns the same ETH.
- Withdrawing more than the balance, or zero, reverts.
- A **reentrancy attacker** contract that re-calls `withdraw()` from `receive()` is blocked; no ETH is stolen from other users.
- If the receiver rejects ETH, the burn is reverted too.
- WETH moved with `transfer` / `transferFrom` can be unwrapped by the new holder.
- Fuzz test (256 random deposit/withdraw amounts): contract ETH always equals `totalSupply()`.
