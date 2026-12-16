// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TokenTimelock} from "../utils/TokenTimelock.sol";
import {IERC20} from "../interfaces/IERC20.sol";
import {LibVaultFactory} from "../libraries/LibVaultFactory.sol";
import {LibDiamond} from "../libraries/LibDiamond.sol";
import {LibErc20Enhanced} from "../libraries/LibERC20Enhanced.sol";

contract VaultFactoryFacet {
    event VaultDestroyed(
        uint256 indexed vaultId,
        address indexed holder,
        uint256 tokensBurned
    );

    function vaultCount() public view returns (uint256) {
        return LibVaultFactory._getVaultCount();
    }

    function getHolderVaults(
        address holder
    ) public view returns (uint256[] memory) {
        return LibVaultFactory._getHolderVaults(holder);
    }

    function getVaultLocationById(
        uint256 vaultId
    ) public view returns (address) {
        return LibVaultFactory._getVaultLocationById(vaultId);
    }

    function getVaultReleaseTime(
        uint256 vaultId
    ) public view returns (uint256) {
        TokenTimelock timelock = TokenTimelock(
            LibVaultFactory._getVaultLocationById(vaultId)
        );
        return timelock.releaseTime();
    }

    function getVaultBalanceById(
        uint256 vaultId
    ) public view returns (uint256) {
        TokenTimelock timelock = TokenTimelock(
            LibVaultFactory._getVaultLocationById(vaultId)
        );
        return timelock.token().balanceOf(address(timelock));
    }

    function getVaultInitialBeneficiary(
        uint256 vaultId
    ) public view returns (address) {
        TokenTimelock timelock = TokenTimelock(
            LibVaultFactory._getVaultLocationById(vaultId)
        );
        return timelock.initialBeneficiary();
    }

    function getVaultFractionalOwnerBalance(
        uint256 vaultId,
        address fractionalOwner
    ) public view returns (uint256 balance) {
        TokenTimelock timelock = TokenTimelock(
            LibVaultFactory._getVaultLocationById(vaultId)
        );
        balance = timelock.balanceOf(fractionalOwner);
    }

    function isVaultDestroyed(uint256 vaultId) public view returns (bool) {
        return LibVaultFactory._isVaultDestroyed(vaultId);
    }

    // Unwinds vaults that should never have existed - a mint sent to the wrong
    // account, or a distribution script that was re-run and minted twice. Burns
    // every PTCN the vault holds and drops it from the holder's open vaults, so
    // getHolderVaults and totalSupply both stop counting it.
    //
    // Takes an array so an entire bad distribution is undone in one transaction
    // rather than one fragile call per vault.
    //
    // This is deliberately not tokenRedemption: a redemption is a producer
    // exchanging tokens for value received, and routing mint errors through it
    // would corrupt that record.
    function destroyVaults(uint256[] calldata vaultIds) external {
        LibErc20Enhanced.enforceNotPaused();
        LibDiamond.enforceIsContractOwner();

        LibVaultFactory.VaultFactoryStorage storage es = LibVaultFactory
            .vaultFactoryStorage();

        for (uint256 i = 0; i < vaultIds.length; i++) {
            uint256 vaultId = vaultIds[i];
            address vaultAddress = es.vaultLocation[vaultId];
            require(
                vaultAddress != address(0),
                "VaultFactory: vault does not exist"
            );
            require(
                !es.vaultDestroyed[vaultId],
                "VaultFactory: vault already destroyed"
            );

            TokenTimelock timelock = TokenTimelock(vaultAddress);
            address holder = timelock.initialBeneficiary();

            // Vault receipts are transferable, and an already deployed
            // TokenTimelock offers no way to burn them - release() is the only
            // path to _burn and it pays out the underlying tokens. So if the
            // receipts have been split among fractional owners, burning the
            // backing would leave them holding a claim on tokens that no longer
            // exist. Refuse unless the beneficiary still holds every receipt.
            require(
                timelock.balanceOf(holder) == timelock.totalSupply(),
                "VaultFactory: vault receipts are not wholly held by the beneficiary"
            );

            uint256 lockedTokens = LibErc20Enhanced.balanceOf(vaultAddress);
            if (lockedTokens > 0) {
                LibErc20Enhanced.burn(lockedTokens, vaultAddress);
            }

            LibVaultFactory._destroyVault(vaultId, holder);

            emit VaultDestroyed(vaultId, holder, lockedTokens);
        }
    }

    function releaseVaultTokens(
        uint256 vaultId
    ) public returns (uint256 remainingSupply) {
        // A destroyed vault holds no tokens, so release would fail anyway when
        // the timelock tried to pay out. Reject it here to say why.
        require(
            !LibVaultFactory._isVaultDestroyed(vaultId),
            "VaultFactoryFacet: vault has been destroyed"
        );
        TokenTimelock timelock = TokenTimelock(
            LibVaultFactory._getVaultLocationById(vaultId)
        );
        require(
            timelock.balanceOf(msg.sender) > 0 ||
                msg.sender == LibDiamond.contractOwner(),
            "VaultFactoryFacet: only beneficiary or owner can release vault tokens"
        );
        remainingSupply = timelock.release(msg.sender);
    }
}
