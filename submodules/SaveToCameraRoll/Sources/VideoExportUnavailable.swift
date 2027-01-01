import AccountContext
import Display
import PresentationDataUtils

/// Manual actions only. Background saves and picker cancellation must never present a dialog.
public func presentVideoExportUnavailable(context: AccountContext) {
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    let text: String
    switch String(strings.primaryComponent.languageCode.prefix(2)).lowercased() {
    case "ru":
        text = "Это видеосообщение пока нельзя сохранить или отправить в другое приложение: исходный файл может показать кадры, которых не видно в чате."
    case "uk":
        text = "Це відеоповідомлення поки не можна зберегти чи надіслати в інший застосунок: вихідний файл може показати кадри, яких не видно в чаті."
    default:
        text = "This video message can’t be saved or shared with another app yet. The original file may show parts of the recording that aren't visible in the chat."
    }
    context.sharedContext.presentGlobalController(textAlertController(context: context, title: nil, text: text, actions: [
        TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})
    ]), nil)
}
