import Foundation

package enum MXLArchiveReaderError: Error, LocalizedError {
    case unzipFailed(String)
    case missingContainer
    case malformedContainer

    package var errorDescription: String? {
        switch self {
        case .unzipFailed(let detail):
            return "Couldn't open this .mxl file: \(detail)"
        case .missingContainer:
            return "This .mxl file is missing its META-INF/container.xml — it doesn't look like a valid compressed MusicXML archive."
        case .malformedContainer:
            return "Couldn't find the score file referenced by this .mxl archive's container.xml."
        }
    }
}

/// Extracts the actual MusicXML score `Data` out of a compressed `.mxl`
/// archive. `.mxl` is a plain ZIP container: `META-INF/container.xml` names
/// the path of the real score file inside via a `<rootfile full-path="...">`
/// attribute.
package enum MXLArchiveReader {

    package static func extractScoreXML(fromArchiveAt url: URL) throws -> Data {
        do {
            let archive = try ZipArchive(data: Data(contentsOf: url))
            return try archive.contents(of: scorePath(in: archive))
        } catch let error as ZipArchive.ZipError {
            throw MXLArchiveReaderError.unzipFailed(error.localizedDescription)
        }
    }

    /// Where the score is in the archive, as its container.xml says.
    package static func scorePath(in archive: ZipArchive) throws -> String {
        let container = "META-INF/container.xml"
        guard archive.entries.contains(where: { $0.path == container }),
              let xml = String(data: try archive.contents(of: container), encoding: .utf8), !xml.isEmpty else {
            throw MXLArchiveReaderError.missingContainer
        }
        guard let path = firstRootFilePath(in: xml) else { throw MXLArchiveReaderError.malformedContainer }
        return path
    }

    /// Pulls the first `<rootfile full-path="...">` attribute out of
    /// container.xml with a small manual scan rather than a full XML parse
    /// — container.xml is a tiny, fixed-shape file, not worth the ceremony.
    package static func firstRootFilePath(in containerXML: String) -> String? {
        guard let tagRange = containerXML.range(of: "<rootfile") else { return nil }
        let afterTag = containerXML[tagRange.upperBound...]
        guard let attrRange = afterTag.range(of: "full-path=\"") else { return nil }
        let afterAttr = afterTag[attrRange.upperBound...]
        guard let closingQuote = afterAttr.firstIndex(of: "\"") else { return nil }
        return String(afterAttr[afterAttr.startIndex..<closingQuote])
    }
}
