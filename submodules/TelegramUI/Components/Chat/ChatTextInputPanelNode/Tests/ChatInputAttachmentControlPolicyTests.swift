import XCTest
@testable import ChatTextInputPanelNode

final class ChatInputAttachmentControlPolicyTests: XCTestCase {
    private func policy(display: Bool = true, media: Bool = true, recording: Bool = false, dictating: Bool = false, draft: Bool = false, custom: Bool = false) -> ChatInputAttachmentControlPolicy {
        return ChatInputAttachmentControlPolicy(displayMediaButton: display, isMediaEnabled: media, isRecording: recording, isDictating: dictating, hasMediaDraft: draft, hasCustomLeftAction: custom)
    }

    func testPaperclipOffersSecondaryActions() {
        let state = self.policy()
        XCTAssertTrue(state.isVisible)
        XCTAssertTrue(state.isEnabled)
        XCTAssertFalse(state.discardsInput)
        XCTAssertTrue(state.allowsSecondaryActions)
    }

    func testDictationDiscardCannotOfferNewDictationOrAIAction() {
        let state = self.policy(dictating: true)
        XCTAssertTrue(state.isVisible)
        XCTAssertTrue(state.isEnabled)
        XCTAssertTrue(state.discardsInput)
        XCTAssertFalse(state.allowsSecondaryActions)
    }

    func testDraftDiscardAndCustomLeftActionRemainDistinct() {
        XCTAssertTrue(self.policy(draft: true).discardsInput)
        XCTAssertFalse(self.policy(draft: true).allowsSecondaryActions)
        XCTAssertFalse(self.policy(draft: true, custom: true).discardsInput)
        XCTAssertTrue(self.policy(dictating: true, draft: true, custom: true).discardsInput)
        XCTAssertTrue(self.policy().allowsSecondaryActions)
    }

    func testHiddenRecordingAndDisabledControlsHaveNoSecondaryActions() {
        for state in [self.policy(display: false), self.policy(recording: true)] {
            XCTAssertFalse(state.isVisible)
            XCTAssertFalse(state.isEnabled)
            XCTAssertFalse(state.allowsSecondaryActions)
        }
        let disabled = self.policy(media: false)
        XCTAssertTrue(disabled.isVisible)
        XCTAssertFalse(disabled.isEnabled)
        XCTAssertFalse(disabled.allowsSecondaryActions)
    }
}
