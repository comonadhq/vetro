import CoreProtocol

public enum SystemMediaKeyTable {
    public static let soundUpKeyType: Int32 = 0
    public static let soundDownKeyType: Int32 = 1
    public static let brightnessUpKeyType: Int32 = 2
    public static let brightnessDownKeyType: Int32 = 3
    public static let muteKeyType: Int32 = 7
    public static let playKeyType: Int32 = 16
    public static let nextKeyType: Int32 = 17
    public static let previousKeyType: Int32 = 18

    public static func mediaKeyType(for action: SystemAction) -> Int32? {
        switch action {
        case .brightnessDown:
            brightnessDownKeyType
        case .brightnessUp:
            brightnessUpKeyType
        case .mediaPrevious:
            previousKeyType
        case .mediaPlayPause:
            playKeyType
        case .mediaNext:
            nextKeyType
        case .volumeMute:
            muteKeyType
        case .volumeDown:
            soundDownKeyType
        case .volumeUp:
            soundUpKeyType
        case .spotlight, .missionControl, .spaceLeft, .spaceRight,
             .appSwitcher, .appExpose, .showDesktop, .showApps:
            nil
        }
    }
}
