import Foundation

enum AppBrand {
    static let displayName = "Serval"
    static let tagline = "配置有序，远近可见"
    static let bundleIdentifier = "io.github.asilencer.serval"
    static let logoResourceName = "serval-app-icon"
    static let logoResourceExtension = "png"
    static let applicationSupportDirectory = "Serval"
    static let diagnosticsLogName = "Serval.log"
}

extension Bundle {
    static let servalResources: Bundle = {
        guard let url = Bundle.main.url(
            forResource: "Serval_Serval",
            withExtension: "bundle"
        ), let bundle = Bundle(url: url) else {
            return .module
        }
        return bundle
    }()
}
