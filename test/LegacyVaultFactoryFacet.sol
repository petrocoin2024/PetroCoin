// Frozen copy of VaultFactoryFacet as deployed before the vault-destruction
// work (commit ad0ca77), used to test the V2_7 upgrade against a diamond that
// already holds vaults. Do not sync this with the live facet - the point is
// that it lacks the new functions.
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TokenTimelock} from "../src/utils/TokenTimelock.sol";
import {IERC20} from "../src/interfaces/IERC20.sol";
import {LibVaultFactory} from "../src/libraries/LibVaultFactory.sol";
import {LibDiamond} from "../src/libraries/LibDiamond.sol";

contract LegacyVaultFactoryFacet {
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

    function releaseVaultTokens(
        uint256 vaultId
    ) public returns (uint256 remainingSupply) {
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
