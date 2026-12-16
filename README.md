# WETH — Wrapped Ether

A wrapper contract that **mints 1 WETH for every 1 ETH deposited**, and lets users **unwrap all or part of their balance** by **burning WETH** and getting **the same amount of ETH** back.

File: [`WETH.sol`](WETH.sol) — plain Solidity `^0.8.20`, no external libraries.

## 1. Why Wrap ETH?

ETH is the native coin of Ethereum, so it does **not** follow the ERC-20 token standard (no `transfer`, `approve`, `transferFrom`). Many DeFi apps (DEXs, lending, NFT marketplaces) only work with ERC-20 tokens.

WETH solves this: it is an ERC-20 token that is always worth exactly 1 ETH, because every WETH is backed by 1 ETH locked inside the contract.

## 2. How It Works

| Action | Function | What happens |
|---|---|---|
| **Wrap** | `deposit()` (payable) or send ETH directly (`receive()`) | Contract keeps the ETH and **mints** the same amount of WETH to the sender. |
| **Unwrap** | `withdraw(amount)` | Contract **burns** `amount` WETH from the sender, **then** sends `amount` ETH back. |
| **Use as ERC-20** | `transfer`, `approve`, `transferFrom`, `balanceOf`, `allowance`, `totalSupply` | Standard ERC-20 behaviour, `18` decimals, same as ETH. |
| **Check backing** | `isFullyBacked()` | Returns `true` when the contract holds at least as much ETH as WETH in circulation. |

**Example:** deposit `5 ETH` → get `5 WETH`. Call `withdraw(2 ether)` → `2 WETH` burned, `2 ETH` returned. You still hold `3 WETH`, and the contract still holds `3 ETH` as backing.

## 3. The Backing Rule

> **The amount of WETH minted must always be backed by the same amount of ETH inside the contract.**

```
address(this).balance >= totalSupply
```

How the contract keeps this true:

- ETH can only **enter** through `deposit()` / `receive()`, and each one **mints exactly `msg.value`**.
- ETH can only **leave** through `withdraw()`, and it **burns exactly the amount sent out**.
- There is **no owner**, no admin withdraw, and no other way to mint or move ETH out.
- If the ETH transfer in `withdraw()` fails, the whole call **reverts**, so the burn is undone too. WETH is never burned without ETH being paid out, and ETH is never paid out without WETH being burned.

(The balance can only ever be *higher* than the supply, e.g. if someone force-sends ETH with `selfdestruct`. It can never be lower.)

## 4. Safe Withdraw: Burn First, Then Send ETH

`withdraw()` follows the **Checks → Effects → Interactions** pattern:

```solidity
function withdraw(uint256 amount) external nonReentrant {
    // 1. Checks
    if (amount == 0) revert ZeroAmount();
    uint256 balance = balanceOf[msg.sender];
    if (balance < amount) revert InsufficientBalance(balance, amount);

    // 2. Effects: burn WETH first
    _burn(msg.sender, amount);

    // 3. Interaction: send the same amount of ETH last
    (bool ok, ) = payable(msg.sender).call{value: amount}("");
    if (!ok) revert EthTransferFailed();

    emit Withdrawal(msg.sender, amount);
}
```

### Reentrancy protection

Sending ETH with `.call` hands control to the receiver. If the receiver is a malicious contract, its `receive()` can try to call `withdraw()` **again** before the first call finishes — this is a **reentrancy attack** (the bug behind the 2016 DAO hack).

This contract has **two layers** of protection:

1. **Burn before send** — the balance is already reduced before ETH leaves, so a re-entering call would see the lower balance and could not withdraw the same WETH twice.
2. **`nonReentrant` guard** — a lock flag (`_status`) is set while `withdraw()` / `deposit()` run. Any re-entry reverts with `ReentrantCall()`, which also makes the outer transaction revert.

## 5. Code Walkthrough (Part by Part)

### 5.1 Token metadata

```solidity
string public constant name = "Wrapped Ether";
string public constant symbol = "WETH";
uint8 public constant decimals = 18;
```

- `name` and `symbol` are what wallets (MetaMask) and block explorers show.
- `decimals = 18` because ETH also has 18 decimals. So `1 WETH = 10^18` smallest units, exactly like `1 ETH = 10^18 wei`. This is what makes the 1:1 mapping simple: `msg.value` in wei is minted directly as WETH units.
- `constant` means the values are baked into the bytecode, cost no storage and can never change.

### 5.2 Balances and supply

```solidity
uint256 public totalSupply;
mapping(address => uint256) public balanceOf;
mapping(address => mapping(address => uint256)) public allowance;
```

- `totalSupply` — total WETH that currently exists. It goes **up on deposit** and **down on withdraw**, so it must always equal the ETH locked in the contract.
- `balanceOf[user]` — how much WETH each address holds.
- `allowance[owner][spender]` — how much WETH `spender` is allowed to move on behalf of `owner` (used by DEXs and other contracts through `transferFrom`).
- Because they are `public`, Solidity auto-creates free read functions `totalSupply()`, `balanceOf(address)` and `allowance(address,address)`.

### 5.3 Reentrancy guard

```solidity
uint256 private constant NOT_ENTERED = 1;
uint256 private constant ENTERED = 2;
uint256 private _status = NOT_ENTERED;

modifier nonReentrant() {
    if (_status == ENTERED) revert ReentrantCall();
    _status = ENTERED;
    _;
    _status = NOT_ENTERED;
}
```

- `_status` is a lock flag.
- When a protected function starts, the modifier checks the lock. If it is already `ENTERED`, someone is calling back in the middle of the function, so it reverts.
- Otherwise it sets the lock, runs the function body (`_;`), and opens the lock again at the end.
- `1` and `2` are used instead of `false`/`true` because changing a storage slot from non-zero to non-zero is cheaper in gas than from zero to non-zero.

### 5.4 Wrapping: `receive()`, `deposit()` and `_deposit()`

```solidity
receive() external payable {
    _deposit();
}

function deposit() external payable {
    _deposit();
}

function _deposit() private nonReentrant {
    if (msg.value == 0) revert ZeroAmount();
    _mint(msg.sender, msg.value);
    emit Deposit(msg.sender, msg.value);
}
```

- `payable` allows the function to receive ETH. The ETH sent (`msg.value`, in wei) is automatically added to the contract's balance **before** the code runs.
- `deposit()` is the normal way to wrap. `receive()` runs when someone sends plain ETH with no function call (e.g. a simple MetaMask send to the contract address), so that ETH is wrapped too instead of being stuck.
- Both call the same private `_deposit()`, so there is one single place where minting happens.
- Sending `0` ETH reverts with `ZeroAmount`.
- `_mint(msg.sender, msg.value)` creates exactly as much WETH as ETH just arrived → backing stays 1:1.
- `Deposit` event lets apps and explorers track wraps.

### 5.5 Unwrapping: `withdraw(amount)`

```solidity
function withdraw(uint256 amount) external nonReentrant {
    if (amount == 0) revert ZeroAmount();
    uint256 balance = balanceOf[msg.sender];
    if (balance < amount) revert InsufficientBalance(balance, amount);

    _burn(msg.sender, amount);

    (bool ok, ) = payable(msg.sender).call{value: amount}("");
    if (!ok) revert EthTransferFailed();

    emit Withdrawal(msg.sender, amount);
}
```

Line by line:

1. `nonReentrant` — locks the function for the whole call.
2. `amount == 0` → revert; unwrapping nothing makes no sense.
3. Reads the caller's WETH balance and reverts with `InsufficientBalance(available, required)` if they ask for more than they have. Any amount up to the balance is allowed, so **part** of the balance can be unwrapped.
4. `_burn(...)` — **first** destroys the WETH (balance and `totalSupply` go down).
5. `.call{value: amount}("")` — **then** sends the same amount of ETH to the caller. `.call` is used instead of `.transfer()` because `.transfer()` only forwards 2300 gas, which can fail for smart-contract wallets.
6. If the ETH send fails, `revert EthTransferFailed()` undoes **everything** in this call, including the burn. The user keeps their WETH and the contract keeps its ETH.
7. `Withdrawal` event records the unwrap.

### 5.6 Backing check: `isFullyBacked()`

```solidity
function isFullyBacked() external view returns (bool) {
    return address(this).balance >= totalSupply;
}
```

- `address(this).balance` = ETH held by the contract; `totalSupply` = WETH in circulation.
- A free `view` function anyone can call to verify that every WETH is covered by ETH.

### 5.7 ERC-20 functions

```solidity
function transfer(address to, uint256 amount) external returns (bool) {
    _transfer(msg.sender, to, amount);
    return true;
}

function approve(address spender, uint256 amount) external returns (bool) {
    if (spender == address(0)) revert ZeroAddress();
    allowance[msg.sender][spender] = amount;
    emit Approval(msg.sender, spender, amount);
    return true;
}

function transferFrom(address from, address to, uint256 amount) external returns (bool) {
    uint256 allowed = allowance[from][msg.sender];
    if (allowed != type(uint256).max) {
        if (allowed < amount) revert InsufficientAllowance(allowed, amount);
        allowance[from][msg.sender] = allowed - amount;
    }
    _transfer(from, to, amount);
    return true;
}
```

- `transfer` — send your own WETH to another address.
- `approve` — give another address (e.g. a DEX) permission to spend up to `amount` of your WETH.
- `transferFrom` — the approved spender moves WETH from `from` to `to`. The allowance is reduced by `amount`. If the allowance is the maximum `uint256` ("unlimited approval"), it is not reduced, which saves gas.
- They return `true` because the ERC-20 standard requires a boolean result.
- These functions only move WETH between users; they never touch ETH, so `totalSupply` and the backing are not affected. Whoever holds the WETH can later unwrap it.

### 5.8 Internal helpers

```solidity
function _transfer(address from, address to, uint256 amount) private {
    if (to == address(0)) revert ZeroAddress();
    uint256 balance = balanceOf[from];
    if (balance < amount) revert InsufficientBalance(balance, amount);
    balanceOf[from] = balance - amount;
    balanceOf[to] += amount;
    emit Transfer(from, to, amount);
}

function _mint(address to, uint256 amount) private {
    totalSupply += amount;
    balanceOf[to] += amount;
    emit Transfer(address(0), to, amount);
}

function _burn(address from, uint256 amount) private {
    balanceOf[from] -= amount;
    totalSupply -= amount;
    emit Transfer(from, address(0), amount);
}
```

- `_transfer` — shared logic for `transfer` and `transferFrom`. Blocks sending to `0x0` (that would lose tokens without releasing ETH) and checks the balance.
- `_mint` — the **only** place WETH is created, called only from `_deposit()`.
- `_burn` — the **only** place WETH is destroyed, called only from `withdraw()`.
- Mint and burn emit `Transfer` from / to `address(0)`, which is the ERC-20 convention wallets and explorers use to show new and destroyed tokens.
- `private` means they cannot be called from outside, so nobody can mint WETH without sending ETH.
- Solidity `0.8+` has built-in overflow / underflow checks, so `balanceOf[from] -= amount` would revert instead of wrapping around.

## 6. Events and Errors

**Events**

| Event | When |
|---|---|
| `Deposit(account, amount)` | ETH wrapped |
| `Withdrawal(account, amount)` | WETH unwrapped |
| `Transfer(from, to, value)` | Any WETH movement; mint is `from = 0x0`, burn is `to = 0x0` |
| `Approval(owner, spender, value)` | Allowance set |

**Custom errors:** `ZeroAmount`, `InsufficientBalance`, `InsufficientAllowance`, `ZeroAddress`, `EthTransferFailed`, `ReentrantCall`.

## 7. Try It in Remix

1. Open [Remix IDE](https://remix.ethereum.org), create `WETH.sol`, and paste the code.
2. **Compile** with Solidity `0.8.20` or newer.
3. **Deploy** `WETH` (no constructor arguments).
4. **Wrap:** in the *Value* field enter `1` and choose `ether`, then click `deposit`.
   - `balanceOf(yourAddress)` → `1000000000000000000` (1 WETH)
   - `totalSupply` → `1000000000000000000`
   - `isFullyBacked` → `true`
5. **Unwrap part:** set *Value* back to `0`, then call `withdraw` with `400000000000000000` (0.4 ETH).
   - Your WETH balance → `0.6 WETH`, and your account gets `0.4 ETH` back.
   - `totalSupply` → `0.6 WETH`, contract ETH balance → `0.6 ETH`, still fully backed.
6. Try `withdraw` with more than your balance → reverts with `InsufficientBalance`.

## 8. Tested Scenarios

The contract was compiled and tested with Foundry (`forge test`) against these cases, all passing:

- Depositing mints WETH 1:1 (through `deposit()` and plain ETH transfers).
- Partial withdraw burns the right amount and returns the same ETH.
- Withdrawing more than the balance, or zero, reverts.
- A **reentrancy attacker** contract that re-calls `withdraw()` from `receive()` is blocked; no ETH is stolen from other users.
- If the receiver rejects ETH, the burn is reverted too.
- WETH moved with `transfer` / `transferFrom` can be unwrapped by the new holder.
- Fuzz test (256 random deposit/withdraw amounts): contract ETH always equals `totalSupply`.
