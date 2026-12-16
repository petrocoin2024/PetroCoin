// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.26;

import "../src/interfaces/IDiamondCut.sol";
import "../src/interfaces/IErc20PetroCoin.sol";
import "../src/facets/DiamondCutFacet.sol";
import "../src/facets/DiamondLoupeFacet.sol";
import "../src/facets/Erc20PetroCoinFacet.sol";
import "../src/facets/VaultFactoryFacet.sol";
import "../src/Diamond.sol";
import "../src/libraries/LibERC20Enhanced.sol";
import "./HelperContract.sol";
import "./LegacyVaultFactoryFacet.sol";

// Every other suite starts from a fresh diamond with every facet cut in at
// once, which proves the logic but not the upgrade. Mainnet is the other
// situation: a diamond that has been minting vaults for a year, with the
// V2_7 selectors cut onto it afterwards.
//
// This suite reproduces that. It stands up a diamond on the pre-destruction
// vault facet, mints vaults through it, and only then applies the same cut
// UpdateMainnetV2_7.sol performs - so the vaults under test were written to
// storage before destroyVaults existed.
contract TestUpgradeToV2_7 is HelperContract {
    Diamond diamond;
    DiamondCutFacet dCutFacet;
    DiamondLoupeFacet dLoupe;
    Erc20PetroCoinFacet erc20;
    LegacyVaultFactoryFacet legacyVaultFactory;
    VaultFactoryFacet vaultFactoryV2_7;

    IDiamondCut ICut;
    IDiamondLoupe ILoupe;
    IErc20PetroCoin IERC20Petro;
    // The diamond seen through the OLD ABI, as everything on chain sees it today.
    LegacyVaultFactoryFacet ILegacyVaultFactory;
    // The same diamond seen through the NEW ABI, valid only after the cut.
    VaultFactoryFacet IVaultFactory;

    address constant PRODUCER = 0x55eb317fF962dE0c9753CF7bFADbbEF4aaa789c8;

    function setUp() public {
        dCutFacet = new DiamondCutFacet();
        dLoupe = new DiamondLoupeFacet();
        erc20 = new Erc20PetroCoinFacet();
        legacyVaultFactory = new LegacyVaultFactoryFacet();

        FacetCut[] memory cut0 = new FacetCut[](1);
        cut0[0] = FacetCut({
            facetAddress: address(dCutFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: generateSelectors("DiamondCutFacet")
        });
        diamond = new Diamond(
            cut0,
            DiamondArgs({
                owner: address(this),
                init: address(0),
                initCalldata: " "
            })
        );

        ICut = IDiamondCut(address(diamond));
        ILoupe = IDiamondLoupe(address(diamond));

        // The pre-V2_7 deployment: loupe, ERC20, and the OLD vault facet.
        FacetCut[] memory cut = new FacetCut[](3);
        cut[0] = FacetCut({
            facetAddress: address(dLoupe),
            action: FacetCutAction.Add,
            functionSelectors: generateSelectors("DiamondLoupeFacet")
        });
        cut[1] = FacetCut({
            facetAddress: address(erc20),
            action: FacetCutAction.Add,
            functionSelectors: generateSelectors("Erc20PetroCoinFacet")
        });
        cut[2] = FacetCut({
            facetAddress: address(legacyVaultFactory),
            action: FacetCutAction.Add,
            functionSelectors: generateSelectors("LegacyVaultFactoryFacet")
        });
        ICut.diamondCut(cut, address(0x0), "");

        IERC20Petro = IErc20PetroCoin(address(diamond));
        ILegacyVaultFactory = LegacyVaultFactoryFacet(address(diamond));
        IVaultFactory = VaultFactoryFacet(address(diamond));

        IERC20Petro.initErc20PetroCoin(
            "PetroCoin",
            "PC",
            0,
            6,
            47304000,
            31536000
        );
    }

    // The cut performed by script/UpdateMainnetV2_7.sol, kept in step with it.
    function applyV2_7Cut() internal {
        vaultFactoryV2_7 = new VaultFactoryFacet();

        bytes4[] memory addSelectors = new bytes4[](2);
        addSelectors[0] = bytes4(keccak256("destroyVaults(uint256[])"));
        addSelectors[1] = bytes4(keccak256("isVaultDestroyed(uint256)"));

        bytes4[] memory replaceSelectors = new bytes4[](1);
        replaceSelectors[0] = bytes4(keccak256("releaseVaultTokens(uint256)"));

        FacetCut[] memory cut = new FacetCut[](2);
        cut[0] = FacetCut({
            facetAddress: address(vaultFactoryV2_7),
            action: FacetCutAction.Add,
            functionSelectors: addSelectors
        });
        cut[1] = FacetCut({
            facetAddress: address(vaultFactoryV2_7),
            action: FacetCutAction.Replace,
            functionSelectors: replaceSelectors
        });

        ICut.diamondCut(cut, address(0x0), "");
    }

    function mintTo(address account, uint256 amount) internal returns (uint256) {
        IERC20Petro.mintProducerTokens(
            account,
            amount,
            1,
            LibErc20Enhanced.AssetCategory.Services
        );
        return ILegacyVaultFactory.vaultCount();
    }

    function ids(uint256 a) internal pure returns (uint256[] memory list) {
        list = new uint256[](1);
        list[0] = a;
    }

    // Sanity check on the premise: before the cut the selector does not exist.
    function testDestroyVaultsIsUnreachableBeforeTheCut() public {
        mintTo(PRODUCER, 19500000000);
        vm.expectRevert();
        IVaultFactory.destroyVaults(ids(1));
    }

    function testCutRoutesSelectorsCorrectly() public {
        applyV2_7Cut();

        assertEq(
            ILoupe.facetAddress(bytes4(keccak256("destroyVaults(uint256[])"))),
            address(vaultFactoryV2_7)
        );
        assertEq(
            ILoupe.facetAddress(
                bytes4(keccak256("isVaultDestroyed(uint256)"))
            ),
            address(vaultFactoryV2_7)
        );
        // Replaced: moved off the old facet onto the new one.
        assertEq(
            ILoupe.facetAddress(
                bytes4(keccak256("releaseVaultTokens(uint256)"))
            ),
            address(vaultFactoryV2_7)
        );
        // Untouched: still served by the facet deployed before the upgrade.
        assertEq(
            ILoupe.facetAddress(bytes4(keccak256("getHolderVaults(address)"))),
            address(legacyVaultFactory)
        );
    }

    // vaultDestroyed was appended to the end of VaultFactoryStorage. If that
    // slot overlapped anything already in use, pre-existing vaults would read
    // back as destroyed.
    function testPreExistingVaultsReadAsNotDestroyed() public {
        uint256 first = mintTo(PRODUCER, 19500000000);
        uint256 second = mintTo(PRODUCER, 2000000000);

        applyV2_7Cut();

        assertFalse(IVaultFactory.isVaultDestroyed(first));
        assertFalse(IVaultFactory.isVaultDestroyed(second));
    }

    // The upgrade must not disturb vault data written before it.
    function testExistingVaultStateSurvivesTheCut() public {
        uint256 vaultId = mintTo(PRODUCER, 19500000000);
        address location = ILegacyVaultFactory.getVaultLocationById(vaultId);
        uint256 releaseTime = ILegacyVaultFactory.getVaultReleaseTime(vaultId);
        uint256 count = ILegacyVaultFactory.vaultCount();

        applyV2_7Cut();

        assertEq(IVaultFactory.getVaultLocationById(vaultId), location);
        assertEq(IVaultFactory.getVaultReleaseTime(vaultId), releaseTime);
        assertEq(IVaultFactory.getVaultBalanceById(vaultId), 19500000000);
        assertEq(IVaultFactory.vaultCount(), count);
        assertEq(IVaultFactory.getHolderVaults(PRODUCER).length, 1);
    }

    // The point of the whole exercise: a vault minted before destroyVaults
    // existed can be destroyed after the upgrade.
    function testDestroysAVaultMintedBeforeTheUpgrade() public {
        uint256 keep = mintTo(PRODUCER, 500000000);
        uint256 duplicate = mintTo(PRODUCER, 19500000000);
        address location = ILegacyVaultFactory.getVaultLocationById(duplicate);
        uint256 supplyBefore = IERC20Petro.totalSupply();

        applyV2_7Cut();
        IVaultFactory.destroyVaults(ids(duplicate));

        assertEq(IERC20Petro.balanceOf(location), 0);
        assertEq(IERC20Petro.totalSupply(), supplyBefore - 19500000000);
        assertTrue(IVaultFactory.isVaultDestroyed(duplicate));
        assertFalse(IVaultFactory.isVaultDestroyed(keep));

        uint256[] memory open = IVaultFactory.getHolderVaults(PRODUCER);
        assertEq(open.length, 1);
        assertEq(open[0], keep);
    }

    // getHolderVaults is NOT part of the cut - it still routes to the facet
    // deployed before the upgrade. It must still see the removal, because the
    // change is to the stored array rather than to read-time filtering.
    function testLegacyGetHolderVaultsSeesTheRemoval() public {
        uint256 keep = mintTo(PRODUCER, 500000000);
        uint256 duplicate = mintTo(PRODUCER, 19500000000);

        applyV2_7Cut();
        IVaultFactory.destroyVaults(ids(duplicate));

        uint256[] memory open = ILegacyVaultFactory.getHolderVaults(PRODUCER);
        assertEq(open.length, 1);
        assertEq(open[0], keep);
    }

    // The replaced releaseVaultTokens must reject destroyed vaults...
    function testReplacedReleaseRejectsDestroyedVault() public {
        uint256 vaultId = mintTo(PRODUCER, 19500000000);

        applyV2_7Cut();
        IVaultFactory.destroyVaults(ids(vaultId));

        vm.warp(block.timestamp + IERC20Petro.getProducerHoldPeriod() + 1);
        vm.prank(PRODUCER);
        vm.expectRevert("VaultFactoryFacet: vault has been destroyed");
        IVaultFactory.releaseVaultTokens(vaultId);
    }

    // ...without breaking release for everyone else, which is the real risk of
    // replacing a selector that is already live.
    function testReplacedReleaseStillWorksForALiveVault() public {
        uint256 vaultId = mintTo(PRODUCER, 19500000000);

        applyV2_7Cut();

        vm.warp(block.timestamp + IERC20Petro.getProducerHoldPeriod() + 1);
        vm.prank(PRODUCER);
        IVaultFactory.releaseVaultTokens(vaultId);

        assertEq(IERC20Petro.balanceOf(PRODUCER), 19500000000);
    }
}
