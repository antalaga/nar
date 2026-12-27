import Foundation

enum DefaultApps {
    /// The place of a photo in Apple Maps.
    static func mapURL(latitude:Double,longitude:Double)->URL? {
        URL(string:"https://maps.apple.com/?ll=\(latitude),\(longitude)&q=\(latitude),\(longitude)")
    }
}
