import Photos

enum PhotoSaver {
    /// Returns a sentence to show the user.
    static func save(_ url: URL) async -> String {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { return "Photos access is off. Turn it on in Settings, or use Share." }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil) }
            return "Saved to Photos."
        } catch { return "Photos couldn't save this file: \(error.localizedDescription)" }
    }
}
