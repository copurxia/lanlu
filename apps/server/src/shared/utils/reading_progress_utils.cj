package lanlu.shared.utils

/**
 * Reading progress protocol helpers.
 *
 * Progress is stored as a 1-based page position (0 = not started, pageCount = finished).
 * Completion is derived from progress and pageCount so every response protocol surface
 * reports the same finished state instead of leaving clients to infer it.
 */
public class ReadingProgressUtils {
    public static func isCompleted(progress: Int32, pageCount: Int64): Bool {
        return pageCount > 0 && Int64(progress) >= pageCount
    }

    public static func isCompleted(progress: Int32, pageCount: Int32): Bool {
        return isCompleted(progress, Int64(pageCount))
    }

    public static func encodeCompletedJson(completed: Bool): String {
        if (completed) {
            return "true"
        }
        return "false"
    }
}
