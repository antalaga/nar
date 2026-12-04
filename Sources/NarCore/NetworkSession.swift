import Foundation

/// One-shot requests use no cookie jar and no on-disk cache.
public enum NetworkSession {
    public static let ephemeral:URLSession = {
        let configuration=URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage=nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache=nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration:configuration)
    }()
}
