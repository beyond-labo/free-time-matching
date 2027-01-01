import CoreTransferable
import UniformTypeIdentifiers

/// The plan as an .ics file, for calendar apps that neither the iPhone's calendar nor Google covers (17.9).
/// The share sheet offers the apps that accept the file.
struct PlanCalendarFile: Transferable {
    let plan: PlanHandoff

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: UTType(filenameExtension: "ics") ?? .calendarEvent) { file in
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: "予定.ics")
            try Data(file.plan.calendarFile(createdAt: Date()).utf8).write(to: url)
            return SentTransferredFile(url)
        }
    }
}
