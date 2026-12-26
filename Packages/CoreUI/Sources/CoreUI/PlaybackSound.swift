import AVFAudio

/// Sound for a video or recording the user chose to play.
///
/// By default iOS treats an app's sound as decoration, which silent mode turns
/// off. `.playback` says the sound is the point, as in Photos or Music.
@MainActor
public enum PlaybackSound {
    public static func begin() {
        // Playing becomes active by itself. If this fails, there's just no
        // sound in silent mode.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    /// Gives the sound back, so music that was playing goes on.
    public static func end() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.soloAmbient, mode: .default)
    }
}
