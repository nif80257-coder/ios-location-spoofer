import UIKit

/// توليد تقرير التشخيص PDF متعدد الصفحات: ورق Letter، خط أحادي المسافة،
/// لفّ الأسطر الطويلة حرفًا بحرف، وترقيم صفحات تلقائي. يُكتب في مجلد Temp للمشاركة.
enum DiagnosticsPDF {

    static func generate(content: String) -> URL? {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792) // US Letter @ 72dpi
        let margin: CGFloat = 40
        let bodyFont = UIFont.monospacedSystemFont(ofSize: 8.5, weight: .regular)
        let titleFont = UIFont.boldSystemFont(ofSize: 18)
        let subtitleFont = UIFont.systemFont(ofSize: 10, weight: .medium)

        let wrapStyle = NSMutableParagraphStyle()
        wrapStyle.lineBreakMode = .byCharWrapping

        let bodyAttributes: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .paragraphStyle: wrapStyle,
            .foregroundColor: UIColor.black
        ]
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: titleFont,
            .foregroundColor: UIColor.black
        ]
        let subtitleAttributes: [NSAttributedString.Key: Any] = [
            .font: subtitleFont,
            .foregroundColor: UIColor.darkGray
        ]

        let maxWidth = pageRect.width - margin * 2
        let data = UIGraphicsPDFRenderer(bounds: pageRect).pdfData { context in
            context.beginPage()
            var y = margin

            func draw(_ text: String, attributes: [NSAttributedString.Key: Any], spacing: CGFloat = 4) {
                let attributed = NSAttributedString(string: text, attributes: attributes)
                let size = attributed.boundingRect(
                    with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin],
                    context: nil
                ).size
                let height = ceil(size.height)
                if y + height > pageRect.height - margin {
                    context.beginPage()
                    y = margin
                }
                attributed.draw(
                    with: CGRect(x: margin, y: y, width: maxWidth, height: height),
                    options: [.usesLineFragmentOrigin],
                    context: nil
                )
                y += height + spacing
            }

            draw("Location Spoofer — Diagnostics Report", attributes: titleAttributes, spacing: 8)
            draw("Generated: \(Date().formatted(date: .abbreviated, time: .standard))", attributes: subtitleAttributes, spacing: 4)
            draw(String(repeating: "─", count: 46), attributes: subtitleAttributes, spacing: 10)

            for line in content.components(separatedBy: "\n") {
                draw(line.isEmpty ? " " : line, attributes: bodyAttributes, spacing: 1)
            }
        }

        let url = FileManager.default.temporaryDirectory
            .appending(path: "location-spoofer-diagnostics.pdf")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
