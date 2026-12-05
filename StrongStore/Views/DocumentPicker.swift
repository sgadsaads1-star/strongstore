import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// UIDocumentPickerViewController (asCopy). SwiftUI's fileImporter inside a
/// sheet that sits over another fileImporter never delivers files (spec bug #1).
struct DocumentPicker: UIViewControllerRepresentable {
    let types: [UTType]
    var multiple = false
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        vc.allowsMultipleSelection = multiple
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
    }
}

enum FileTypes {
    static let ipa = UTType(filenameExtension: "ipa") ?? .data
    static let p12 = UTType(filenameExtension: "p12") ?? .data
    static let provision = UTType(filenameExtension: "mobileprovision") ?? .data
    static let certificateSet: [UTType] = [p12, provision, .zip, .data]
}
