import Foundation
public enum BackupPolicy {
    public static func allows(connected: Bool, cellular: Bool, video: Bool, photosOnCellular: Bool, videosOnCellular: Bool) -> Bool {
        connected && (!cellular || (video ? videosOnCellular : photosOnCellular))
    }
}
