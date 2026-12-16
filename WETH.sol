// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title WETH - Wrapped Ether
/// @notice Deposit ETH to mint WETH 1:1. Burn WETH to get the same amount of ETH back.
/// @dev Invariant: totalSupply of WETH is always backed by at least that much ETH held
///      by this contract (address(this).balance >= totalSupply).
///      - ETH only enters through deposit()/receive(), which mint exactly msg.value.
///      - ETH only leaves through withdraw(), which burns exactly the amount sent out.
///      withdraw() follows Checks-Effects-Interactions (burn first, then send ETH)
///      and is also protected by a reentrancy guard.
contract WETH {
    // ----- ERC-20 metadata -----

    string public constant name = "Wrapped Ether";
    string public constant symbol = "WETH";
    uint8 public constant decimals = 18;

    // ----- ERC-20 state -----

    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    // ----- Reentrancy guard -----

    uint256 private constant NOT_ENTERED = 1;
    uint256 private constant ENTERED = 2;
    uint256 private _status = NOT_ENTERED;

    // ----- Events -----

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    event Deposit(address indexed account, uint256 amount);
    event Withdrawal(address indexed account, uint256 amount);

    // ----- Errors -----

    error ZeroAmount();
    error InsufficientBalance(uint256 available, uint256 required);
    error InsufficientAllowance(uint256 available, uint256 required);
    error ZeroAddress();
    error EthTransferFailed();
    error ReentrantCall();

    modifier nonReentrant() {
        if (_status == ENTERED) revert ReentrantCall();
        _status = ENTERED;
        _;
        _status = NOT_ENTERED;
    }

    // ----- Wrap: ETH -> WETH -----

    /// @notice Sending plain ETH to the contract wraps it, same as deposit().
    receive() external payable {
        _deposit();
    }

    /// @notice Deposit ETH and receive the same amount of WETH (1 ETH = 1 WETH).
    function deposit() external payable {
        _deposit();
    }

    function _deposit() private nonReentrant {
        if (msg.value == 0) revert ZeroAmount();

        // The ETH (msg.value) is already in the contract, so minting the same
        // amount keeps every WETH backed by 1 ETH.
        _mint(msg.sender, msg.value);

        emit Deposit(msg.sender, msg.value);
    }

    // ----- Unwrap: WETH -> ETH -----

    /// @notice Burn `amount` WETH and receive the same amount of ETH.
    /// @dev Part of the balance can be unwrapped; the rest stays as WETH.
    ///      Order matters: 1) checks, 2) burn WETH (effects), 3) send ETH (interaction).
    ///      Because the balance is reduced before the ETH call, a re-entering caller
    ///      would already see the lower balance; nonReentrant blocks re-entry entirely.
    /// @param amount Amount of WETH to unwrap, in wei.
    function withdraw(uint256 amount) external nonReentrant {
        // 1. Checks
        if (amount == 0) revert ZeroAmount();
        uint256 balance = balanceOf[msg.sender];
        if (balance < amount) revert InsufficientBalance(balance, amount);

        // 2. Effects: burn WETH first
        _burn(msg.sender, amount);

        // 3. Interaction: send the same amount of ETH last
        (bool ok, ) = payable(msg.sender).call{value: amount}("");
        if (!ok) revert EthTransferFailed(); // reverts the burn too

        emit Withdrawal(msg.sender, amount);
    }

    // ----- Backing check -----

    /// @notice True when the contract holds at least as much ETH as WETH in circulation.
    /// @dev Should always be true. Balance can only be higher (e.g. ETH force-sent
    ///      via selfdestruct), never lower.
    function isFullyBacked() external view returns (bool) {
        return address(this).balance >= totalSupply;
    }

    // ----- ERC-20 functions -----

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

    // ----- Internal helpers -----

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
}
