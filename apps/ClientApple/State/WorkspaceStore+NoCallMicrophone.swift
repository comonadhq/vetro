#if !VETRO_CALL_MICROPHONE
    import CoreProtocol

    struct CallMicrophone {
        let features: ProtocolFeatureSet = []
    }

    struct ClientMicrophone {}

    extension WorkspaceStore {
        var isMicrophoneRunning: Bool { false }
        func microphoneListenersChanged(to _: MicrophoneListeners) {}
        func sceneChangedForMicrophone(isInBackground _: Bool) {}
        func pauseMicrophoneIfHidden() {}
        func interruptMicrophone() {}
        func endMicrophoneForSessionEnd() {}
    }
#endif
