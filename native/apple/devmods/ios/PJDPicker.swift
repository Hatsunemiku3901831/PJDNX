import UIKit
import UniformTypeIdentifiers

// Open any file in place: filtering by type fails when another app has claimed .xci.
final class PJDPicker: NSObject, UIDocumentPickerDelegate {
    private static var open: PJDPicker? // The picker does not retain its delegate.
    private let done: ([URL]) -> Void
    private init(_ done: @escaping ([URL]) -> Void) { self.done = done }

    static func show(folder: Bool, from page: UIViewController, done: @escaping ([URL]) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [folder ? .folder : .item])
        picker.allowsMultipleSelection = !folder
        picker.shouldShowFileExtensions = true
        open = PJDPicker(done)
        picker.delegate = open
        page.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        PJDPicker.open = nil
        done(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { PJDPicker.open = nil }
}
