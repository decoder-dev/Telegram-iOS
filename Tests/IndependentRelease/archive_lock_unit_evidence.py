"""Require the complete real Mac XCTest inventory of the ArchiveLock harness.

These are the production session/settings and hidden-account state machine
compiled in the repository harness, not app-hosted native UI tests.
"""
from pathlib import Path
import re
import sys

METHODS = (
    'HiddenAccountsTests/testOwnerHidesSeveralOtherAccounts',
    'HiddenAccountsTests/testAnAccountCannotHideItselfAndAHiddenAccountHidesNobody',
    'HiddenAccountsTests/testShowingAgainAndRemovingThePasswordAndSigningOut',
    'HiddenAccountsTests/testOlderOrEmptyDataDecodesAsNothingHidden',
    'HiddenAccountsTests/testChangingOwnerRevokesAnEarlierUnlock',
    'HiddenAccountsTests/testShowingAndHidingAgainRequiresFreshAuthorization',
    'HiddenAccountsTests/testUnchangedOwnerPreservesAnAuthorizedSession',
    'HiddenAccountsTests/testOnlyTheOwnersSettingsTapsListItsHiddenAccountsAndOnlyItsPasswordOpensThem',
    'HiddenAccountsTests/testOpeningTheOwnersArchiveOpensWhatItHides',
    'HiddenAccountsTests/testRelockDropsTheRevealAndEveryOpenedAccount',
    'HiddenAccountsTests/testAnOwnerThatLostItsPasswordRevealsNothing',
    'HiddenAccountsTests/testStateSignalDeliversChanges',
    'ArchiveSessionTests/testProtectedSessionAndAccountSwitch',
    'ArchiveSessionTests/testRelockInvalidatesPendingAuthenticationEvenBeforeUnlock',
    'ArchiveSessionTests/testUnprotectedAccountRetainsStockBehavior',
    'ArchiveSessionTests/testLockedPeerCacheIsReplacedOnAccountChange',
    'ArchiveSessionTests/testUnlockBelongsToTheAccountItWasEnteredOn',
    'ArchiveSessionTests/testVisibleRowUnlockRequiresMatchingRecordAndPeer',
    'ArchiveSessionTests/testDeferredAuthorizationCannotUnlockAfterRelockOrSamePeerRebind',
    'ArchiveSessionTests/testAtoBtoADoesNotCarryTheUnlockOfAnIdenticalPeerId',
    'ArchiveSessionTests/testIndividualChatRelocksWithoutRequiringArchiveProtection',
    'ArchiveSessionTests/testPresentationFenceIsSynchronousAndScopedToExactLogin',
    'ArchiveSettingsTests/testLegacyCredentialSurvivesUnrelatedSettingsWrite',
    'ArchiveSettingsTests/testSuccessfulMigrationAndRemovalDoNotRestoreLegacyCredential',
    'ArchiveSettingsTests/testLockTargetsDefaultToBothAndSurviveEveryOtherWrite',
    'ArchiveSettingsTests/testAtLeastOneTargetStaysLockedAndNothingIsLockedWithoutAPassword',
    'ArchiveSettingsTests/testIndividualChatLockPreservesItsScopeAndRoundTrips',
    'ArchiveSettingsTests/testOpaqueProtectionPresentationRevisionSurvivesEveryOtherWrite',
    'RowPreviewSourceTests/testRecognizesOnlyTheExactSourceAndItsCurrentAccount',
    'RowPreviewSourceTests/testReuseDoesNotKeepTheOldChatOrFollowAnotherRowsSource',
)
CASE_PASS = re.compile(r"Test Case ['\"]-?\[?(?:[\w.]+\.)?(\w+)[. ](test\w+)\]?['\"] passed")


def verify_archive_lock_log(log):
    actual = [f"{suite}/{method}" for suite, method in CASE_PASS.findall(log)]
    if len(actual) != len(METHODS) or set(actual) != set(METHODS):
        raise ValueError("Missing or duplicated exact ArchiveLock XCTest method passes")
    if not re.search(rf"Executed {len(METHODS)} tests, with 0 failures", log):
        raise ValueError("Missing exact ArchiveLock XCTest zero-failure summary")
    if re.search(r"Test Case [^\n]+ failed", log):
        raise ValueError("ArchiveLock XCTest failure in log")
    return len(actual)


if __name__ == "__main__":
    try:
        count = verify_archive_lock_log(Path(sys.argv[1]).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise SystemExit(str(error))
    print(f"Verified {count} exact Mac ArchiveLock XCTest passes")
