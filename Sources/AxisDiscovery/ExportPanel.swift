import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the File menu exports: the rows of the list, as shown. Not a focused value, because that is
/// gone while the Settings window is in front.
@MainActor
@Observable
final class ExportedDevices {
    var rows: [Device] = []
}

struct ExportButton: View {
    let exported: ExportedDevices

    var body: some View {
        Button("Export to Spreadsheet…") { ExportPanel.run(exported.rows) }
            .disabled(exported.rows.isEmpty)
    }
}

@MainActor
enum ExportPanel {
    private static var current: NSSavePanel?

    static func run(_ devices: [Device]) {
        // The menu item stays available while the dialog is open: don't stack a second one on top.
        if let current {
            current.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "Axis Discovery \(Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())).csv"
        current = panel
        // The list as it was when the export was chosen, even if a scan changes it meanwhile.
        panel.begin { response in
            current = nil
            guard response == .OK, let url = panel.url else { return }
            do {
                try CSVExport.data(for: devices).write(to: url, options: .atomic)
            } catch {
                // Otherwise the finished dialog stays visible behind the message.
                panel.orderOut(nil)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "The list could not be saved"
                alert.informativeText = "\(error.localizedDescription)\n\nTry another folder, or check that the disk is not full."
                alert.runModal()
            }
        }
    }
}
