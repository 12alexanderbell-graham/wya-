import SwiftUI
import UIKit
import Vision
import PDFKit

/// APPLE'S OWN CAMERA, full screen (as its photo picker and share sheet are Apple's own): a photo taken now, as JPEG
/// data, or nil when it was cancelled. Used by Verify's Camera way and Details' Photos.
struct CameraPicker: UIViewControllerRepresentable {
    let done: (Data?) -> Void
    static var available: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ u: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

/// A TICKET'S WORDS (Verify's Ticket way, 2-3 Oct ): the text read off a boarding pass, a
/// ticket or a booking, from a photo of it or its PDF, on the phone (Apple's Vision; nothing leaves the phone until
/// you send). Its first two pages at most.
nonisolated enum TicketReader {
    static func text(_ url: URL) -> String? {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        var images: [CGImage] = []
        if url.pathExtension.lowercased() == "pdf", let doc = PDFDocument(url: url) {
            // a PDF that carries its words: read them straight
            if let s = doc.string, s.count > 20 { return s }
            for i in 0 ..< min(2, doc.pageCount) {
                guard let pg = doc.page(at: i) else { continue }
                let b = pg.bounds(for: .mediaBox)
                let k = 2000 / max(b.width, b.height)
                let ui = pg.thumbnail(of: CGSize(width: b.width * k, height: b.height * k), for: .mediaBox)
                if let c = ui.cgImage { images.append(c) }
            }
        } else if let d = try? Data(contentsOf: url), let ui = UIImage(data: d), let c = ui.cgImage {
            images.append(c)
        }
        guard !images.isEmpty else { return nil }
        var out: [String] = []
        for c in images {
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate
            r.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: c).perform([r])
            out += (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        return out.joined(separator: "\n")
    }

    /// the place, or one of its towns, named in the ticket's words (whole words, case and accents ignored)
    static func names(_ text: String, any: [String]) -> String? {
        let fold: (String) -> String = { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let t = " " + fold(text).map { $0.isLetter ? $0 : " " }.reduce("") { $0 + String($1) } + " "
        for n in any where n.count >= 4 {
            let w = " " + fold(n).map { $0.isLetter ? $0 : " " }.reduce("") { $0 + String($1) } + " "
            if t.contains(w) { return n }
        }
        return nil
    }
}
