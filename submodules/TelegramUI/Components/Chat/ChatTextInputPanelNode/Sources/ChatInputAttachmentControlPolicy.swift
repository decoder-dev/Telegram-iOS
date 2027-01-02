/// The composer reuses the attachment control as the discard button for a
/// voice draft or active dictation. Its accessibility role and secondary
/// actions must reflect the actual tap rather than the idle paperclip icon.
struct ChatInputAttachmentControlPolicy: Equatable {
    let isVisible: Bool
    let isEnabled: Bool
    let discardsInput: Bool
    let allowsSecondaryActions: Bool

    init(displayMediaButton: Bool, isMediaEnabled: Bool, isRecording: Bool, isDictating: Bool, hasMediaDraft: Bool, hasCustomLeftAction: Bool) {
        self.isVisible = displayMediaButton && !isRecording
        self.isEnabled = self.isVisible && isMediaEnabled
        self.discardsInput = isDictating || (hasMediaDraft && !hasCustomLeftAction)
        self.allowsSecondaryActions = self.isEnabled && !self.discardsInput
    }
}
