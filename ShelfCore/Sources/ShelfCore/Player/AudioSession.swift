import AVFoundation

public enum AudioSession {
    /// Sets the session up for spoken audio and, on iPhone, makes it
    /// active. On the watch the session is only configured here: making
    /// it active is `activate()`, which can take a moment and can fail.
    public static func configureForPlayback() {
        let session = AVAudioSession.sharedInstance()
        do {
            #if os(watchOS)
            // Long-form audio is what lets a watch app keep playing with
            // the screen off, through Bluetooth headphones.
            try session.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio, options: [])
            #else
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true, options: [])
            #endif
        } catch {
            #if DEBUG
            print("[AudioSession] Failed to configure: \(error)")
            #endif
        }
    }

    /// Makes the session active before playback starts, and says whether
    /// it did. On the watch this is where the system looks for headphones
    /// and, finding none, asks the listener to pick a route; it answers
    /// false when they cancel. On iPhone it is `configureForPlayback`.
    public static func activate() async -> Bool {
        configureForPlayback()
        #if os(watchOS)
        return (try? await AVAudioSession.sharedInstance().activate(options: [])) ?? false
        #else
        return true
        #endif
    }

    public static func deactivate() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        } catch {
            // Non-fatal
        }
    }

    /// The names of the outputs audio is going to now ("AirPods Pro").
    public static var outputNames: [String] {
        AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portName)
    }
}
