import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PresentationDataUtils
import AccountContext
import ItemListUI

private struct RecordingRow: ItemListNodeEntry {
    let url: URL?
    let date: Date
    let title: String
    let detail: String
    var stableId: String { self.url?.lastPathComponent ?? "info" }
    var section: ItemListSectionId { 0 }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.date != rhs.date { return lhs.date > rhs.date }
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        guard let url else {
            return ItemListTextItem(presentationData: presentationData, text: .plain(self.title), sectionId: self.section)
        }
        let choose = arguments as! (URL, String) -> Void
        return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: self.title, label: self.detail, sectionId: self.section, style: .blocks, action: {
            choose(url, self.title)
        })
    }
}

public func bananaRecordingsController(context: AccountContext) -> ViewController {
    let directory = BananaRecordingStore.directory(accountPath: context.account.basePath)
    let refresh = ValuePromise<Int>(0)
    let generation = Atomic<Int>(value: 0)
    let russian = ForkPresentationLanguage.prefersRussianStrings
    let bindings = context.sharedContext.applicationBindings
    let choose: (URL, String) -> Void = { url, title in
        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
        let sheet = ActionSheetController(presentationData: context.sharedContext.currentPresentationData.with { $0 })
        sheet.setItemGroups([ActionSheetItemGroup(items: [
            ActionSheetTextItem(title: title, parseMarkdown: false),
            ActionSheetButtonItem(title: strings.Conversation_ContextMenuShare, color: .accent, action: { [weak sheet] in
                sheet?.dismissAnimated()
                let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                guard let view = bindings.getTopWindow()?.rootViewController?.view else { return }
                activity.popoverPresentationController?.sourceView = view
                activity.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
                bindings.presentNativeController(activity)
            }),
            ActionSheetButtonItem(title: strings.Common_Delete, color: .destructive, action: { [weak sheet] in
                sheet?.dismissAnimated()
                let alert = UIAlertController(title: russian ? "Удалить запись с устройства?" : "Delete recording from this device?", message: title, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: strings.Common_Cancel, style: .cancel))
                alert.addAction(UIAlertAction(title: strings.Common_Delete, style: .destructive, handler: { _ in
                    DispatchQueue.global(qos: .utility).async {
                        let removed = (try? FileManager.default.removeItem(at: url)) != nil
                        DispatchQueue.main.async {
                            if !removed {
                                let failure = UIAlertController(title: russian ? "Не удалось удалить запись" : "Could not delete recording", message: nil, preferredStyle: .alert)
                                failure.addAction(UIAlertAction(title: strings.Common_OK, style: .default))
                                bindings.presentNativeController(failure)
                            }
                            refresh.set(generation.modify { $0 + 1 })
                        }
                    }
                }))
                bindings.presentNativeController(alert)
            })
        ]), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in sheet?.dismissAnimated() })
        ])])
        context.sharedContext.mainWindow?.presentInGlobalOverlay(sheet)
    }
    let rows = refresh.get()
    |> deliverOn(Queue.concurrentDefaultQueue())
    |> map { _ -> [RecordingRow] in
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .creationDateKey]
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        } catch CocoaError.fileReadNoSuchFile {
            urls = []
        } catch {
            let title = russian ? "Не удалось открыть папку записей. Попробуйте открыть раздел ещё раз." : "Could not load recordings. Try reopening this screen."
            return [RecordingRow(url: nil, date: .distantFuture, title: title, detail: "")]
        }
        var entries: [RecordingRow] = []
        for url in urls {
            guard url.lastPathComponent.hasPrefix("Call-"), ["mp4", "m4a"].contains(url.pathExtension),
                  let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true, info.isSymbolicLink == false,
                  let date = info.creationDate, let size = info.fileSize, size > 0 else { continue }
            let title = DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .medium)
            let detail = url.pathExtension.uppercased() + " · " + ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            entries.append(RecordingRow(url: url, date: date, title: title, detail: detail))
        }
        if entries.isEmpty {
            let title = russian ? "Пока нет записей. Здесь появятся видеозвонки, которые вы запишете на этом устройстве." : "No recordings yet. Video calls you record on this device will appear here."
            return [RecordingRow(url: nil, date: .distantFuture, title: title, detail: "")]
        }
        let info = russian ? "Записи этого аккаунта хранятся на устройстве. Перед выходом из аккаунта сохраните нужные файлы." : "Recordings are stored on this device for this account. Export any files you want to keep before logging out."
        return [RecordingRow(url: nil, date: .distantFuture, title: info, detail: "")] + entries.sorted()
    }
    let signal = combineLatest(context.sharedContext.presentationData, rows)
    |> deliverOnMainQueue
    |> map { data, entries -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let presentation = ItemListPresentationData(data)
        let state = ItemListControllerState(presentationData: presentation, title: .text(russian ? "Записи видеозвонков" : "Video Call Recordings"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back))
        return (state, (ItemListNodeState(presentationData: presentation, entries: entries, style: .blocks), choose))
    }
    return ItemListController(context: context, state: signal)
}
