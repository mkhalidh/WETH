// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts@5.4.0/token/ERC20/ERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts@5.4.0/utils/ReentrancyGuard.sol";

/// @title WETH - Wrapped Ether
/// @notice Deposit ETH to mint WETH 1:1. Burn WETH to get the same amount of ETH back.
/// @dev Built on OpenZeppelin Contracts 5.4.0 (ERC20 + ReentrancyGuard).
///      Invariant: address(this).balance >= totalSupply().
///      ETH only enters through deposit()/receive() (mint exactly msg.value) and only
///      leaves through withdraw() (burn exactly the amount sent). No owner, no admin mint.
contract WETH is ERC20, ReentrancyGuard {
    /// @notice Emitted when ETH is wrapped into WETH.
    event Deposit(address indexed account, uint256 amount);

    /// @notice Emitted when WETH is unwrapped back into ETH.
    event Withdrawal(address indexed account, uint256 amount);

    /// @notice Thrown when depositing or withdrawing zero.
    error ZeroAmount();

    /// @notice Thrown when withdrawing more WETH than the caller holds.
    error InsufficientBalance(uint256 available, uint256 required);

    /// @notice Thrown when sending ETH back to the caller fails.
    error EthTransferFailed();

    constructor() ERC20("Wrapped Ether", "WETH") {}

    /// @notice Wrap ETH sent directly to the contract (same as deposit()).
    receive() external payable nonReentrant {
        _deposit();
    }

    /// @notice Deposit ETH and receive the same amount of WETH (1 ETH = 1 WETH).
    function deposit() external payable nonReentrant {
        _deposit();
    }

    /// @notice Burn `amount` WETH and receive the same amount of ETH. Partial amounts allowed.
    /// @dev Checks-Effects-Interactions: check balance, burn WETH, then send ETH.
    ///      A failed ETH transfer reverts the whole call, including the burn.
    /// @param amount Amount of WETH to unwrap, in wei.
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

    /// @notice True when the contract holds at least as much ETH as WETH in circulation.
    function isFullyBacked() external view returns (bool) {
        return address(this).balance >= totalSupply();
    }

    /// @dev Shared mint logic. Not marked nonReentrant: the external callers already are,
    ///      so the guard is never entered twice in one call.
    function _deposit() private {
        if (msg.value == 0) revert ZeroAmount();
        _mint(msg.sender, msg.value);
        emit Deposit(msg.sender, msg.value);
    }
}
